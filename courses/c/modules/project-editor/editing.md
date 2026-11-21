---
id: editing
title: "Editing and saving"
summary: "Wire the buffer's edits to the keyboard so typing, Enter and Backspace change the text, and write the buffer back to disk with a clean, truncating save."
minutes: 16
objectives:
  - Turn keystrokes into buffer edits through the editor's state
  - Serialize the buffer and write it to a file, truncating the old contents
  - Track a dirty flag so the editor knows there are unsaved changes
sources:
  - title: "Build Your Own Text Editor: a text editor"
    url: https://viewsourcecode.org/snaptoken/kilo/05.aTextEditor.html
  - title: "open(2) manual page"
    url: https://man7.org/linux/man-pages/man2/open.2.html
  - title: "write(2) manual page"
    url: https://man7.org/linux/man-pages/man2/write.2.html
resources:
  - title: "cppreference: integer and string conversions"
    url: https://en.cppreference.com/w/c/io
    kind: reference
    note: Why the editor writes with the raw open/write, not buffered stdio, while drawing.
---

The buffer knows how to change, and the keyboard knows how to type. This lesson connects them.
Each editing key becomes one call into the buffer, through a thin layer in `main.c` that also
moves the cursor and marks the text modified. Then the editor earns its name. It writes the
buffer back to a file. The edits themselves were tested last lesson, and what is new here is the
wiring and the save, so this lesson is driven as a whole editor and graded by what lands on
disk.

## Keystrokes become edits

The editor keeps a cursor as a row `cy` and a column `cx`. Three small functions in `main.c` turn
keys into buffer edits at the cursor. They route through an `undo_*` layer that, for now, only
performs the edit, and the undo lesson gives that layer its memory. Typing a printable byte
inserts it and steps the cursor right. In the finished `main.c`:

```c
static void insert_char(int c) {
    if (E.cy == buf_nrows(&E.buf)) buf_insert_row(&E.buf, E.cy, "", 0);
    undo_insert_char(E.hist, &E.buf, E.cy, E.cx, c);
    E.cx++;
    E.dirty = 1;
}
```

Enter splits the row at the cursor and drops to the start of the new line. Backspace either
deletes the byte to the left of the cursor or, at the start of a line, joins this line onto the
one above, and the cursor lands where the join happened:

```c
static void del_char(void) {
    if (E.cx == 0 && E.cy == 0) return;
    if (E.cx > 0) {
        undo_delete_char(E.hist, &E.buf, E.cy, E.cx - 1);
        E.cx--;
    } else {
        E.cx = buf_len(&E.buf, E.cy - 1);
        undo_join_row(E.hist, &E.buf, E.cy - 1);
        E.cy--;
    }
    E.dirty = 1;
}
```

Each sets `E.dirty = 1`, the *dirty flag*, a single int that says the buffer has changes not yet
saved. The status bar shows it and, later, the quit path respects it.

## Saving the buffer

`buf_to_text` walks the rows and joins them with `'\n'` into one freshly allocated block, which
`editor_save` writes to the file. The write uses `open` with `O_TRUNC`, so the file is cut to
length first and no bytes of an older, longer version survive:

```c
size_t len;
char *text = buf_to_text(&E.buf, &len);
int fd = open(E.filename, O_RDWR | O_CREAT | O_TRUNC, 0644);
if (fd != -1 && write(fd, text, len) == (ssize_t)len) {
    close(fd);
    free(text);
    E.dirty = 0;
    set_status_message("%zu bytes written to disk", len);
}
```

On success the dirty flag clears and the status line reports the byte count. If the buffer has
no filename yet, the editor prompts for one on the message line first.

## Driven as a whole editor

Typing and saving change the terminal and the disk, so the check drives the real editor. With the
task below finished, `cy-tty` types `hello`, Enter, `world`, then Ctrl-S, a filename, Enter, and
Ctrl-Q, one key or word per line of its second argument, and the file is read back:

```console
$ cy-tty . "hello
Enter
world
C-s
out.txt
Enter
C-q"
hello
world
~
…
out.txt - 2 lines                                                            2/2
12 bytes written to disk
$ cat out.txt
hello
world
```

The cut lines are the tildes on rows 4 to 22. Two lines typed, one file written, every byte
accounted for. `hello\nworld\n` is twelve bytes, and the status line said so before the editor
quit. Write the keys as one quoted argument, as here. The task's check builds the same argument
with `printf ... | cy-tty . "$(cat)"`, which works because the checks run under `sh`. In the
sandbox's zsh the last stage of a pipeline runs in the shell itself, `$(cat)` never sees the
pipe, and `cy-tty` would type nothing.

```quiz
id: why-o-trunc
question: Why does `editor_save` open the file with `O_TRUNC`?
options:
  - text: It cuts the file to zero length first, so a shorter save leaves none of the previous, longer contents behind.
    correct: true
    why: Without truncation the write only overwrites a prefix, and any older bytes past the new end remain.
  - text: '`O_TRUNC` is required whenever `O_CREAT` is used.'
    why: The two are independent. `O_CREAT` makes the file if absent, and `O_TRUNC` empties an existing one.
  - text: It makes `write` append instead of overwrite.
    why: Appending is `O_APPEND`, and `O_TRUNC` empties the file before writing.
  - text: It flushes the operating system's write cache.
    why: Truncation is about the file's length, not cache flushing.
explain: 'Without `O_TRUNC`, writing a shorter buffer overwrites only the first bytes and leaves the old tail in place. `O_TRUNC` empties the file first, so what is on disk is exactly what was written.'
```

```quiz
id: dirty-flag
question: What does the editor's `dirty` flag track?
options:
  - text: Whether the buffer has been changed since it was last loaded or saved.
    correct: true
    why: Every edit sets it and a successful save clears it, so it marks unsaved changes.
  - text: Whether the file on disk is corrupt.
    why: It is about unsaved in-memory edits, not file integrity.
  - text: Whether the screen needs redrawing.
    why: The screen is redrawn every loop, and dirty is about unsaved edits, not drawing.
  - text: Whether the cursor has moved.
    why: Moving the cursor is not an edit and does not set dirty.
explain: 'The dirty flag is set by every edit and cleared by a successful save, so a non-zero value means the buffer holds changes not yet written to disk. The status bar and the quit path both read it.'
```

## Wire up editing and saving

```task
id: edit-and-save
title: Type, edit and save
goal: |
  In the project's `main.c`, `insert_char`, `insert_newline`, `del_char` and `editor_save` are
  stubs, so typing does nothing and Ctrl-S cannot write a file. Implement them against the
  buffer edits from last lesson: insert a byte and step right, split the row on Enter, delete or
  join on Backspace, and save by serializing the buffer with `buf_to_text` and writing it to the
  file. Each edit sets `E.dirty`, and a successful save clears it.
hints:
  - "In `insert_char`, if `E.cy` is the phantom line past the end, add a row first, then insert and step the cursor right."
  - "In `del_char`, when `E.cx > 0` delete the byte to the left, and at column 0 join onto the row above and move up."
  - "In `editor_save`, `buf_to_text` gives the bytes and length, then `open(..., O_RDWR|O_CREAT|O_TRUNC, 0644)` and `write`."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/editing.sh
  prepare_editing
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: typed text is edited and saved to the file exactly
    run: |
      cd /home/learner/lab/project-editor/editor
      rm -f out.txt
      printf 'hello\nEnter\nworld\nC-s\nout.txt\nEnter\nC-q\n' | cy-tty . "$(cat)" >/dev/null 2>&1
      cat out.txt
    expect: |-
      hello
      world
solution: |
  cd /home/learner/lab/project-editor/editor
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <ctype.h>
  #include <errno.h>
  #include <fcntl.h>
  #include <stdarg.h>
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include <termios.h>
  #include <unistd.h>
  #include <sys/ioctl.h>
  #include "editor.h"

  #define EDITOR_VERSION "0.9"
  #define TAB_STOP 8
  #define QUIT_TIMES 1   /* extra Ctrl-Q presses needed to quit a modified file */

  enum key {
      KEY_BACKSPACE = 127,
      KEY_LEFT = 1000, KEY_RIGHT, KEY_UP, KEY_DOWN,
      KEY_DEL, KEY_HOME, KEY_END, KEY_PAGE_UP, KEY_PAGE_DOWN
  };
  #define CTRL(k) ((k) & 0x1f)

  struct editor {
      buffer buf;
      undo  *hist;
      size_t cx, cy;             /* cursor in chars: column, row */
      size_t rx;                 /* cursor's render column */
      size_t rowoff, coloff;     /* scroll offsets */
      int    rows, cols;         /* screen size (text area excludes 2 lines) */
      char  *filename;
      int    dirty;
      char   msg[120];
      struct termios orig;
  };
  static struct editor E;

  /* ---- a growable output string, so a whole frame is one write() ---- */
  struct abuf { char *b; size_t len; };
  static void ab_append(struct abuf *a, const char *s, size_t n) {
      char *nb = realloc(a->b, a->len + n);
      if (!nb) return;
      memcpy(&nb[a->len], s, n);
      a->b = nb;
      a->len += n;
  }
  static void ab_free(struct abuf *a) { free(a->b); }

  /* ---- terminal ---- */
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

      if (c != '\x1b') return (unsigned char)c;

      char seq[3];
      if (read(STDIN_FILENO, &seq[0], 1) != 1) return '\x1b';
      if (read(STDIN_FILENO, &seq[1], 1) != 1) return '\x1b';
      if (seq[0] == '[') {
          if (seq[1] >= '0' && seq[1] <= '9') {
              if (read(STDIN_FILENO, &seq[2], 1) != 1) return '\x1b';
              if (seq[2] == '~') switch (seq[1]) {
                  case '1': return KEY_HOME;
                  case '3': return KEY_DEL;
                  case '4': return KEY_END;
                  case '5': return KEY_PAGE_UP;
                  case '6': return KEY_PAGE_DOWN;
                  case '7': return KEY_HOME;
                  case '8': return KEY_END;
              }
          } else switch (seq[1]) {
              case 'A': return KEY_UP;
              case 'B': return KEY_DOWN;
              case 'C': return KEY_RIGHT;
              case 'D': return KEY_LEFT;
              case 'H': return KEY_HOME;
              case 'F': return KEY_END;
          }
      } else if (seq[0] == 'O') {
          switch (seq[1]) { case 'H': return KEY_HOME; case 'F': return KEY_END; }
      }
      return '\x1b';
  }

  static void get_window_size(void) {
      struct winsize ws;
      if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
          E.cols = 80;   /* fall back so a pipe or odd terminal still works */
          E.rows = 24;
      } else {
          E.cols = ws.ws_col;
          E.rows = ws.ws_row;
      }
      E.rows -= 2;   /* leave room for the status bar and the message line */
  }

  /* ---- status message ---- */
  static void set_status_message(const char *fmt, ...) {
      va_list ap;
      va_start(ap, fmt);
      vsnprintf(E.msg, sizeof(E.msg), fmt, ap);
      va_end(ap);
  }

  /* ---- rendering ---- */
  static void scroll(void) {
      E.rx = 0;
      if (E.cy < buf_nrows(&E.buf)) {
          erow r = { .chars = (char *)buf_text(&E.buf, E.cy), .len = buf_len(&E.buf, E.cy) };
          E.rx = row_cx_to_rx(&r, E.cx);
      }
      if (E.cy < E.rowoff) E.rowoff = E.cy;
      if (E.cy >= E.rowoff + (size_t)E.rows) E.rowoff = E.cy - E.rows + 1;
      if (E.rx < E.coloff) E.coloff = E.rx;
      if (E.rx >= E.coloff + (size_t)E.cols) E.coloff = E.rx - E.cols + 1;
  }

  static const char *hl_colour(unsigned char h) {
      switch (h) {
          case HL_NUMBER:  return "\x1b[31m";   /* red */
          case HL_STRING:  return "\x1b[35m";   /* magenta */
          case HL_COMMENT: return "\x1b[36m";   /* cyan */
          case HL_KEYWORD: return "\x1b[33m";   /* yellow */
          default:         return "\x1b[39m";   /* default */
      }
  }

  static void draw_rows(struct abuf *a) {
      int in_comment = 0;
      for (int y = 0; y < E.rows; y++) {
          size_t filerow = E.rowoff + (size_t)y;
          if (filerow >= buf_nrows(&E.buf)) {
              if (buf_nrows(&E.buf) == 0 && y == E.rows / 3) {
                  char welcome[80];
                  int wl = snprintf(welcome, sizeof(welcome),
                                    "editor -- version %s", EDITOR_VERSION);
                  if (wl > E.cols) wl = E.cols;
                  int pad = (E.cols - wl) / 2;
                  if (pad) { ab_append(a, "~", 1); pad--; }
                  while (pad--) ab_append(a, " ", 1);
                  ab_append(a, welcome, (size_t)wl);
              } else {
                  ab_append(a, "~", 1);
              }
          } else {
              /* render this row, highlight it (threading the block-comment state), draw the
               * visible slice with colour runs */
              erow r = { .chars = (char *)buf_text(&E.buf, filerow),
                         .len = buf_len(&E.buf, filerow) };
              row_render(&r);
              in_comment = hl_row(&r, in_comment);
              size_t len = r.rlen > E.coloff ? r.rlen - E.coloff : 0;
              if (len > (size_t)E.cols) len = (size_t)E.cols;
              const char *rp = r.render + E.coloff;
              unsigned char *hp = r.hl + E.coloff;
              int cur = -1;
              for (size_t j = 0; j < len; j++) {
                  if ((int)hp[j] != cur) {
                      cur = hp[j];
                      const char *col = hl_colour(hp[j]);
                      ab_append(a, col, strlen(col));
                  }
                  ab_append(a, &rp[j], 1);
              }
              ab_append(a, "\x1b[39m", 5);
              free(r.render);   /* chars is borrowed from the buffer; free only what render made */
              free(r.hl);
          }
          ab_append(a, "\x1b[K", 3);   /* clear to end of line */
          ab_append(a, "\r\n", 2);
      }
  }

  static void draw_status_bar(struct abuf *a) {
      ab_append(a, "\x1b[7m", 4);
      char left[120], right[40];
      int ll = snprintf(left, sizeof(left), "%.40s - %zu lines%s",
                        E.filename ? E.filename : "[no name]",
                        buf_nrows(&E.buf), E.dirty ? " (modified)" : "");
      int rl = snprintf(right, sizeof(right), "%zu/%zu", E.cy + 1, buf_nrows(&E.buf));
      if (ll > E.cols) ll = E.cols;
      ab_append(a, left, (size_t)ll);
      for (int i = ll; i < E.cols; i++) {
          if (E.cols - i == rl) { ab_append(a, right, (size_t)rl); break; }
          ab_append(a, " ", 1);
      }
      ab_append(a, "\x1b[m", 3);
      ab_append(a, "\r\n", 2);
  }

  static void draw_message_bar(struct abuf *a) {
      ab_append(a, "\x1b[K", 3);
      size_t len = strlen(E.msg);
      if (len > (size_t)E.cols) len = (size_t)E.cols;
      ab_append(a, E.msg, len);
  }

  static void refresh_screen(void) {
      scroll();
      struct abuf a = { .b = nullptr, .len = 0 };
      ab_append(&a, "\x1b[?25l", 6);   /* hide the cursor while we redraw */
      ab_append(&a, "\x1b[H", 3);      /* home */
      draw_rows(&a);
      draw_status_bar(&a);
      draw_message_bar(&a);
      char buf[32];
      int n = snprintf(buf, sizeof(buf), "\x1b[%zu;%zuH",
                       (E.cy - E.rowoff) + 1, (E.rx - E.coloff) + 1);
      ab_append(&a, buf, (size_t)n);
      ab_append(&a, "\x1b[?25h", 6);   /* show the cursor */
      write(STDOUT_FILENO, a.b, a.len);
      ab_free(&a);
  }

  /* ---- a one-line prompt in the message bar ---- */
  static char *prompt(const char *fmt, void (*cb)(char *, int)) {
      size_t cap = 128, len = 0;
      char *buf = malloc(cap);
      buf[0] = '\0';
      for (;;) {
          set_status_message(fmt, buf);
          refresh_screen();
          int c = read_key();
          if (c == KEY_DEL || c == CTRL('h') || c == KEY_BACKSPACE) {
              if (len) buf[--len] = '\0';
          } else if (c == '\x1b') {
              set_status_message("");
              if (cb) cb(buf, c);
              free(buf);
              return nullptr;
          } else if (c == '\r') {
              if (len) { set_status_message(""); if (cb) cb(buf, c); return buf; }
          } else if (!iscntrl(c) && c < 128) {
              if (len + 1 >= cap) { cap *= 2; buf = realloc(buf, cap); }
              buf[len++] = (char)c;
              buf[len] = '\0';
          }
          if (cb) cb(buf, c);
      }
  }

  /* ---- editing, every change through the undo layer ---- */
  static void insert_char(int c) {
      if (E.cy == buf_nrows(&E.buf)) buf_insert_row(&E.buf, E.cy, "", 0);
      undo_insert_char(E.hist, &E.buf, E.cy, E.cx, c);
      E.cx++;
      E.dirty = 1;
  }

  static void insert_newline(void) {
      if (E.cy == buf_nrows(&E.buf)) buf_insert_row(&E.buf, E.cy, "", 0);
      undo_split_row(E.hist, &E.buf, E.cy, E.cx);
      E.cy++;
      E.cx = 0;
      E.dirty = 1;
  }

  static void del_char(void) {
      if (E.cy == buf_nrows(&E.buf)) return;
      if (E.cx == 0 && E.cy == 0) return;
      if (E.cx > 0) {
          undo_delete_char(E.hist, &E.buf, E.cy, E.cx - 1);
          E.cx--;
      } else {
          E.cx = buf_len(&E.buf, E.cy - 1);
          undo_join_row(E.hist, &E.buf, E.cy - 1);
          E.cy--;
      }
      E.dirty = 1;
  }

  /* ---- file i/o ---- */
  static void editor_open(const char *filename) {
      free(E.filename);
      E.filename = strdup(filename);
      FILE *fp = fopen(filename, "r");
      if (!fp) { set_status_message("new file"); return; }
      if (fseek(fp, 0, SEEK_END) == 0) {
          long sz = ftell(fp);
          rewind(fp);
          if (sz > 0) {
              char *data = malloc((size_t)sz);
              size_t got = fread(data, 1, (size_t)sz, fp);
              buf_load(&E.buf, data, got);
              free(data);
          }
      }
      fclose(fp);
      E.dirty = 0;
  }

  static void editor_save(void) {
      if (!E.filename) {
          E.filename = prompt("Save as: %s (ESC to cancel)", nullptr);
          if (!E.filename) { set_status_message("save cancelled"); return; }
      }
      size_t len;
      char *text = buf_to_text(&E.buf, &len);
      int fd = open(E.filename, O_RDWR | O_CREAT | O_TRUNC, 0644);
      if (fd != -1) {
          if (write(fd, text, len) == (ssize_t)len) {
              close(fd);
              free(text);
              E.dirty = 0;
              set_status_message("%zu bytes written to disk", len);
              return;
          }
          close(fd);
      }
      free(text);
      set_status_message("save failed: %s", strerror(errno));
  }

  /* ---- incremental search ---- */
  static void find_cb(char *query, int key) {
      static size_t last_row = 0, last_col = 0;
      static int direction = 1;
      if (key == '\r' || key == '\x1b') { last_row = 0; last_col = 0; direction = 1; return; }
      if (key == KEY_RIGHT || key == KEY_DOWN) direction = 1;
      else if (key == KEY_LEFT || key == KEY_UP) direction = -1;
      else { last_row = E.cy; last_col = E.cx; direction = 1; }
      if (query[0] == '\0') return;

      size_t fr = last_row, fc = last_col;
      if (direction == 1) fc = (key == KEY_RIGHT || key == KEY_DOWN) ? last_col + 1 : last_col;
      match m = buf_find(&E.buf, query, fr, fc, direction);
      if (!m.found && direction == 1) m = buf_find(&E.buf, query, 0, 0, 1);   /* wrap */
      if (m.found) {
          E.cy = m.row;
          E.cx = m.col;
          last_row = m.row;
          last_col = m.col;
          E.rowoff = buf_nrows(&E.buf);   /* scroll() then puts the match on the top row */
      }
  }

  static void editor_find(void) {
      size_t scx = E.cx, scy = E.cy, sco = E.coloff, sro = E.rowoff;
      char *q = prompt("Search: %s (arrows, ESC to cancel)", find_cb);
      if (q) free(q);
      else { E.cx = scx; E.cy = scy; E.coloff = sco; E.rowoff = sro; }
  }

  /* ---- keyboard ---- */
  static void move_cursor(int key) {
      size_t rowlen;
      switch (key) {
          case KEY_LEFT:
              if (E.cx != 0) E.cx--;
              else if (E.cy > 0) { E.cy--; E.cx = buf_len(&E.buf, E.cy); }
              break;
          case KEY_RIGHT:
              if (E.cy < buf_nrows(&E.buf) && E.cx < buf_len(&E.buf, E.cy)) E.cx++;
              else if (E.cy < buf_nrows(&E.buf)) { E.cy++; E.cx = 0; }
              break;
          case KEY_UP:    if (E.cy > 0) E.cy--; break;
          case KEY_DOWN:  if (E.cy < buf_nrows(&E.buf)) E.cy++; break;
      }
      rowlen = E.cy < buf_nrows(&E.buf) ? buf_len(&E.buf, E.cy) : 0;
      if (E.cx > rowlen) E.cx = rowlen;
  }

  static void process_keypress(void) {
      static int quit_times = QUIT_TIMES;
      int c = read_key();
      switch (c) {
          case '\r':
              insert_newline();
              break;
          case CTRL('q'):
              if (E.dirty && quit_times > 0) {
                  set_status_message("WARNING! Unsaved changes. Press Ctrl-Q %d more time%s to quit.",
                                     quit_times, quit_times == 1 ? "" : "s");
                  quit_times--;
                  return;
              }
              write(STDOUT_FILENO, "\x1b[H", 3);
              exit(0);
          case CTRL('s'):
              editor_save();
              break;
          case CTRL('f'):
              editor_find();
              break;
          case CTRL('z'):
              if (undo_undo(E.hist, &E.buf)) { E.dirty = 1; set_status_message("undid one change"); }
              else set_status_message("nothing to undo");
              break;
          case CTRL('y'):
              if (undo_redo(E.hist, &E.buf)) { E.dirty = 1; set_status_message("redid one change"); }
              else set_status_message("nothing to redo");
              break;
          case KEY_HOME: E.cx = 0; break;
          case KEY_END:  if (E.cy < buf_nrows(&E.buf)) E.cx = buf_len(&E.buf, E.cy); break;
          case KEY_BACKSPACE:
          case CTRL('h'):
              del_char();
              break;
          case KEY_DEL:
              move_cursor(KEY_RIGHT);
              del_char();
              break;
          case KEY_PAGE_UP:
          case KEY_PAGE_DOWN: {
              int times = E.rows;
              while (times--) move_cursor(c == KEY_PAGE_UP ? KEY_UP : KEY_DOWN);
              break;
          }
          case KEY_UP: case KEY_DOWN: case KEY_LEFT: case KEY_RIGHT:
              move_cursor(c);
              break;
          case CTRL('l'):
          case '\x1b':
              break;
          default:
              if (!iscntrl(c) && c < 128) insert_char(c);
              break;
      }
      quit_times = QUIT_TIMES;
  }

  int main(int argc, char *argv[]) {
      E.buf = buf_new();
      E.hist = undo_new();
      enable_raw();
      get_window_size();
      if (argc >= 2) editor_open(argv[1]);
      set_status_message("HELP: Ctrl-S save | Ctrl-Q quit | Ctrl-F find | Ctrl-Z undo");
      for (;;) {
          refresh_screen();
          process_keypress();
      }
  }
  C
  cy-build .
```

````mistakes
Open the save file without `O_TRUNC` and a save that makes the file shorter leaves the old tail
behind. `notrunc.c` saves `hi\n` the way `editor_save` would, minus the flag:

```c
#include <fcntl.h>
#include <unistd.h>

int main(void) {
    int fd = open("doc.txt", O_RDWR | O_CREAT, 0644);   /* no O_TRUNC */
    write(fd, "hi\n", 3);
    close(fd);
    return 0;
}
```

Run it over a file that held `a long first version\n`:

```console
$ gcc -std=c23 -Wall -Wextra notrunc.c -o notrunc
$ printf 'a long first version\n' > doc.txt
$ ./notrunc
$ cat doc.txt
hi
ong first version
$ wc -c doc.txt
21 doc.txt
```

The `write` replaced only the first three bytes, `a l`, and everything past them is the previous
version, now stitched onto the new one, so the file is still 21 bytes long. The file looks
corrupt and the editor looks buggy, but the mistake is one missing flag. `O_TRUNC` empties the file before the write, so its length becomes
exactly what you wrote. The same care applies to the dirty flag: forget to clear it on a
successful save and the editor will keep warning about unsaved changes it has already written.
````
