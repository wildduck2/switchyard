---
id: polishing
title: "Polishing"
summary: "Finish the editor: a window-size query with a fallback, a status bar that shows the dirty state, and a quit that guards unsaved changes behind a confirmation."
minutes: 15
objectives:
  - Read the terminal size with a fallback when the query fails
  - Show the modified state in the status bar
  - Guard a quit with unsaved changes behind a confirmation
sources:
  - title: "Build Your Own Text Editor: a text editor (status bar and quit)"
    url: https://viewsourcecode.org/snaptoken/kilo/05.aTextEditor.html
  - title: "ioctl_tty(2): TIOCGWINSZ"
    url: https://man7.org/linux/man-pages/man2/ioctl_tty.2.html
  - title: "Modern C, 3rd edition: a first project"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "console_codes(4): the SGR attributes"
    url: https://man7.org/linux/man-pages/man4/console_codes.4.html
    kind: reference
    note: The inverse-video attribute the status bar uses, and how to turn it off.
---

The editor works. It opens, edits, searches, highlights, and undoes. This last lesson is the
polish that makes it safe and pleasant. It asks the terminal how big it is, with a sensible
answer when it cannot, it shows in the status bar when there are unsaved changes, and, the one
graded here, it refuses to throw away unsaved work on a careless Ctrl-Q. None of these change the
text model. They guard the edges, which is what finishing a program is mostly about.

## Knowing the size, even when you cannot ask

The editor reads the terminal's rows and columns with the `TIOCGWINSZ` ioctl, as [[terminals]]
showed. The polish is the fallback. If the query fails, because output is a pipe or the terminal
is unusual, it does not leave the size at zero and draw nothing. It assumes a standard 80 by 24
so the program still runs. In `main.c`:

```c
static void get_window_size(void) {
    struct winsize ws;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == -1 || ws.ws_col == 0) {
        E.cols = 80; E.rows = 24;   /* a sane default when the terminal cannot say */
    } else {
        E.cols = ws.ws_col; E.rows = ws.ws_row;
    }
    E.rows -= 2;   /* leave room for the status bar and the message line */
}
```

Two rows are held back, one for the status bar, drawn in inverse video with `\x1b[7m`, and one
for the message line that shows prompts and notices.

## Showing unsaved changes, and guarding the quit

The status bar already names the file and its line count, and polish adds the dirty state, so a
modified buffer reads `(modified)`. And the quit respects it. A clean buffer quits on Ctrl-Q at
once, but a modified one warns and makes you press Ctrl-Q again, so a mistyped key never discards
work. The finished handler's Ctrl-Q case reads:

```c
case CTRL('q'):
    if (E.dirty && quit_times > 0) {
        set_status_message("WARNING! Unsaved changes. Press Ctrl-Q %d more time%s to quit.",
                           quit_times, quit_times == 1 ? "" : "s");
        quit_times--;
        return;
    }
    write(STDOUT_FILENO, "\x1b[H", 3);
    exit(0);
```

`quit_times` is `static`, so it keeps its value between keypresses and counts down across them.
Any other key resets it, because the handler sets it back to `QUIT_TIMES` at its end, so the
confirmation only counts consecutive Ctrl-Q presses. With the task below finished, drive it with
one typed byte and a Ctrl-Q, and the warning appears instead of the editor vanishing:

```console
$ cy-tty . "x
C-q"
x
~
…
[no name] - 1 lines (modified)                                               1/1
WARNING! Unsaved changes. Press Ctrl-Q 1 more time to quit.
```

The cut lines are the tildes on rows 4 to 22. The status bar shows `(modified)` because a byte
was typed, and the first Ctrl-Q warns instead of quitting. On a clean buffer, the same Ctrl-Q
would have exited straight away.

```quiz
id: winsize-fallback
question: Why does `get_window_size` fall back to 80 by 24 when the `TIOCGWINSZ` ioctl fails?
options:
  - text: The query fails when output is not a terminal, such as a pipe, and a zero size would make the editor draw nothing, so a default keeps it usable.
    correct: true
    why: Guarding the failure with a sane default means the program still runs instead of drawing an empty or broken screen.
  - text: 80 by 24 is the only size a terminal can be.
    why: Terminals come in many sizes, and 80 by 24 is a conventional default.
  - text: The ioctl always fails, so the real size is never used.
    why: It usually succeeds on a real terminal, and the fallback is only for when it does not.
  - text: It makes the editor faster.
    why: The fallback is about robustness when the size is unknown, not speed.
explain: '`TIOCGWINSZ` fails when there is no terminal to ask, for instance when output is a pipe. Rather than leave the size at zero and draw an empty screen, the editor assumes a standard 80 by 24 so it still works.'
```

```quiz
id: quit-static
question: Why is `quit_times` declared `static` inside the keypress handler?
options:
  - text: So its value persists between keypresses and can count consecutive Ctrl-Q presses down to zero.
    correct: true
    why: A plain local would be reinitialised every call, so the count could never decrease across presses.
  - text: So it is shared between threads.
    why: The editor is single-threaded, and `static` here is about persistence across calls, not threads.
  - text: Because `const` variables must be `static`.
    why: It is neither const nor required to be static for that reason. static makes it keep its value.
  - text: To make it visible to other source files.
    why: A function-local `static` has no linkage and is private to the function. What it changes is lifetime, not linkage.
explain: 'A function-local `static` keeps its value between calls. `quit_times` must count down across several keypresses, so it cannot be a plain local that resets to QUIT_TIMES each time the handler runs. Any non-Ctrl-Q key resets it on purpose.'
```

## Guard the quit

```task
id: quit-guard
title: Confirm before discarding changes
goal: |
  In the project's `main.c`, Ctrl-Q quits immediately even with unsaved changes. Add the guard:
  when the buffer is dirty and the static `quit_times` counter is still above zero, show a
  warning on the message line, count the counter down, and return without quitting; otherwise
  quit. Reset the counter at the end of the handler so only consecutive Ctrl-Q presses count.
  Driven with a typed byte then Ctrl-Q, the message line must warn about unsaved changes.
hints:
  - "Declare `static int quit_times = QUIT_TIMES;` at the top of `process_keypress`, set it back to `QUIT_TIMES` at the end of the handler, and put the guard in the Ctrl-Q case."
  - "When `E.dirty` and `quit_times > 0`, call `set_status_message(...)`, decrement, and `return` before the exit."
  - "A clean buffer skips the guard and quits at once, so the counter only matters when there are unsaved changes."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/polishing.sh
  prepare_polishing
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: a modified buffer warns instead of quitting on the first Ctrl-Q
    run: |
      cd /home/learner/lab/project-editor/editor
      printf 'x\nC-q\nC-q\n' | cy-tty . "$(cat)" 2>/dev/null
    match: '[\s\S]*Unsaved changes[\s\S]*'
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
The guard needs both halves, the counter you set and the check that reads it. Write half of it,
declaring and resetting `quit_times` but never reading it in a working confirmation, and the
compiler notices the variable is set and never used. Delete the `if` block from the finished
Ctrl-Q case and `cy-build` reports it by its flag, which the grader treats as a failed build:

```console
$ cy-build .
-Wunused-but-set-variable
```

`cy-build` prints only the names of the warnings that fired. Compile the folder with plain `gcc`
to see the warning itself:

```console
$ gcc -std=c23 -Wall -Wextra *.c -o x
…
main.c: In function 'process_keypress':
main.c:388:16: warning: variable 'quit_times' set but not used [-Wunused-but-set-variable]
  388 |     static int quit_times = QUIT_TIMES;
      |                ^~~~~~~~~~
```

The cut lines are a warning that `main.c` redefines `CTRL`, a macro glibc's `<termios.h>`
already defines, which carries no `-W` flag and so does not appear in `cy-build`'s list. The
warning about `quit_times` is pointing at the real gap. A counter that nothing reads is a
confirmation that never happens, and a Ctrl-Q on a modified buffer would quit and lose the work.
The fix is to finish the guard so the counter is both read, in the Ctrl-Q case, and reset, at the
end of the handler. Losing unsaved changes to a stray keystroke is the kind of bug a user never forgives,
which is why the last thing the editor learns is to ask first.
````
