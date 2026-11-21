---
id: opening-files
title: "Opening and drawing a file"
summary: "Give the editor a text buffer: load a file's bytes into an array of rows, render each row with its tabs expanded, and draw the visible window with a status bar as the cursor scrolls."
minutes: 18
objectives:
  - Store text as an array of rows behind the editor's header
  - Split a file's bytes into rows and render tabs to columns
  - Draw a scrolling window of the buffer with a status bar
sources:
  - title: "Build Your Own Text Editor: a text viewer"
    url: https://viewsourcecode.org/snaptoken/kilo/04.aTextViewer.html
  - title: "cppreference: fread"
    url: https://en.cppreference.com/w/c/io/fread
  - title: "Modern C, 3rd edition: a rounding error (dynamic arrays)"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "fseek / ftell for file size"
    url: https://man7.org/linux/man-pages/man3/fseek.3.html
    kind: reference
    note: The seek-to-end then tell trick for sizing a file before reading it.
---

So far the editor draws tildes. Now it gets something to draw, text. This lesson introduces the
part of the project the rest of the module tests against, the *buffer*, the editor's model of the
text, and wires it to the screen so opening a file shows the file, scrolls as the cursor moves,
and reports what it is looking at in a status bar.

## The text as an array of rows

There are clever buffer representations, such as a gap buffer or a piece table, but the one that
is easy to test and fast enough for an editor is an *array of rows*. Each row is one line of text
with its newline stripped, and the buffer is a growable array of them. Two structs in `editor.h`
say so:

```c
typedef struct {
    char          *chars;    /* the row's bytes, NUL-terminated, no newline */
    size_t         len;      /* bytes before the NUL */
    char          *render;   /* the row with tabs expanded, what the screen draws */
    size_t         rlen;     /* bytes in render */
    unsigned char *hl;       /* one highlight code per render byte, filled later */
} erow;

typedef struct {
    erow  *rows;
    size_t nrows;
    size_t cap;
} buffer;
```

`chars` is the literal text, and `render` is what you draw, because a tab in `chars` is one byte
but spans several columns on screen. Keeping them apart is how an editor puts the cursor in the
right place on a line full of tabs. The header also declares the two functions this lesson fills
in, `buf_load`, which turns a file's bytes into rows, and `row_render`, which turns a row's
`chars` into its `render`.

## Loading a file into rows

`buf_load` walks the bytes and cuts a new row at every `\n`, dropping a `\r` before it so a file
with Windows line endings still loads cleanly. A file that ends in a newline does not get a
phantom empty row at the end. The finished `buffer.c` has:

```c
void buf_load(buffer *b, const char *data, size_t len) {
    buf_free(b);
    size_t start = 0;
    for (size_t i = 0; i < len; i++) {
        if (data[i] == '\n') {
            size_t l = i - start;
            if (l > 0 && data[start + l - 1] == '\r') l--;
            buf_insert_row(b, b->nrows, &data[start], l);
            start = i + 1;
        }
    }
    if (start < len) { /* a last line with no trailing newline */
        size_t l = len - start;
        if (l > 0 && data[start + l - 1] == '\r') l--;
        buf_insert_row(b, b->nrows, &data[start], l);
    }
}
```

`buf_insert_row` copies the bytes into a fresh, NUL-terminated `chars` and calls `row_render`.
Rendering expands each tab to spaces up to the next multiple of eight, the tab stop, so a byte
count and a column count stay distinct. The finished `row.c` has:

```c
void row_render(erow *r) {
    size_t tabs = 0;
    for (size_t i = 0; i < r->len; i++)
        if (r->chars[i] == '\t') tabs++;
    free(r->render);
    r->render = malloc(r->len + tabs * (TAB_STOP - 1) + 1);   /* +1 for the NUL */
    size_t k = 0;
    for (size_t i = 0; i < r->len; i++) {
        if (r->chars[i] == '\t') {
            r->render[k++] = ' ';
            while (k % TAB_STOP != 0) r->render[k++] = ' ';
        } else {
            r->render[k++] = r->chars[i];
        }
    }
    r->render[k] = '\0';
    r->rlen = k;
    /* ... give hl one byte per rendered byte, all normal for now ... */
}
```

`main.c` reads the file with `fread`, hands the bytes to `buf_load`, and draws the rows that fit
on screen, scrolling when the cursor moves past an edge. A status bar on the second-to-last line
names the file and its line count. With the task below finished and the folder built with
`cy-build`, keep a 17-line C file, `sample.c`, somewhere outside the project folder, because
`cy-build` compiles every `.c` file in the folder and a second `main` would break the link. From
the directory that holds it, run the editor on it in an 80x24 terminal:

```console
$ ~/lab/project-editor/editor/prog sample.c
#include <stdio.h>

/* count the vowels in a word */
int vowels(const char *s) {
    int n = 0;
    for (int i = 0; s[i]; i++) {
        char c = s[i];
        if (c == 'a' || c == 'e' || c == 'i' || c == 'o' || c == 'u')
            n = n + 1;
    }
    return n;
}

int main(void) {
    printf("%d\n", vowels("switchyard"));
    return 0;
}
~
~
~
~
~
sample.c - 17 lines                                                         1/17
HELP: Ctrl-S save | Ctrl-Q quit | Ctrl-F find | Ctrl-Z undo
```

The 17 lines fill rows 1 to 17, the rows past the end of the file are still tildes, and the
status bar on row 23 shows the name and `1/17`, the cursor on line 1 of 17. A longer file scrolls
under the window as you move down. Ctrl-Q quits.

## Testing the load, not the screen

The screen is driven by hand, and the loading is tested. The task's second check runs `cy-test`
on the folder with a test of its own on standard input. The test includes `editor.h`, builds a
buffer from a block of bytes, and checks the rows and the tab expansion exactly, under the
sanitizers, and `cy-test` prints `ok` when it passes.

That `ok` means `buf_load` split `"first\nsecond\nthird\n"` into exactly three rows and no
trailing empty one, and `row_render` turned `"a\tb"` into `"a       b"`, nine columns wide. The
drawing in `main.c` is left out of the test, because the logic worth checking lives behind the
header.

```quiz
id: chars-vs-render
question: Why does each row keep both `chars` and a separate `render`?
options:
  - text: A tab is one byte in `chars` but several columns on screen, so `render` holds the expanded form the display draws and positions the cursor against.
    correct: true
    why: With the literal bytes and the drawn columns kept apart, the editor can place the cursor correctly on lines with tabs.
  - text: '`render` is a backup copy in case `chars` is freed.'
    why: They hold different content, expanded against literal, so it is not a backup.
  - text: '`chars` is for reading the file and `render` is for writing it back.'
    why: Saving writes `chars`, and `render` exists only for display.
  - text: The two store the file twice for speed.
    why: It is not duplication for speed. `render` is the tab-expanded view, a different string.
explain: A tab occupies one byte but advances the cursor to the next tab stop. `render` is the row with tabs expanded to spaces, so screen columns and byte offsets do not have to be the same number.
```

```quiz
id: load-trailing-newline
question: After `buf_load` on the bytes `"one\ntwo\n"`, how many rows does the buffer hold?
options:
  - text: Two.
    correct: true
    why: Each newline ends a row, and the trailing newline does not start an empty third row.
  - text: Three, the third being empty.
    why: '`buf_load` only adds a final row for leftover bytes after the last newline, and here there are none.'
  - text: One, the whole string.
    why: The loader cuts a new row at every newline, giving two rows here.
  - text: Four.
    why: There are two lines of text, so the loader produces two rows.
explain: '`buf_load` ends a row at each `\n`. A file ending in a newline has no bytes after the last one, so it produces no phantom empty final row, and `"one\ntwo\n"` loads as exactly two rows.'
```

## Load a file into the buffer

```task
id: load-and-render
title: Split bytes into rows and render tabs
goal: |
  In the project, `buf_load` and `row_render` are stubs. `buf_load` empties the buffer without
  reading the bytes, and `row_render` leaves `render` empty. Implement both. `buf_load` must
  split `data` at each `\n`, dropping a trailing `\r`, and `buf_insert_row` each line, with no
  empty final row when the file ends in a newline. `row_render` must expand each tab to spaces
  up to the next multiple of 8, set `rlen`, and give `hl` one byte per rendered byte.
hints:
  - "In `buf_load`, track the start of the current line and, at each `\\n`, insert bytes `[start, i)` minus a trailing `\\r`."
  - "In `row_render`, count the tabs first, then `malloc(len + tabs * (TAB_STOP - 1) + 1)` so there is room for the NUL."
  - "After the last byte, add a final row only if `start < len`."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/opening-files.sh
  prepare_opening_files
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: load splits lines and render expands tabs
    run: |
      cy-test /home/learner/lab/project-editor/editor <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include <stdlib.h>
      #include "editor.h"
      CY_TEST(load_splits_lines) {
          buffer b = buf_new();
          const char *f = "first\nsecond\nthird\n";
          buf_load(&b, f, strlen(f));
          CY_ASSERT_EQ(buf_nrows(&b), 3);
          CY_ASSERT_STR(buf_text(&b, 0), "first");
          CY_ASSERT_STR(buf_text(&b, 2), "third");
          buf_free(&b);
      }
      CY_TEST(load_no_trailing_empty_row) {
          buffer b = buf_new();
          const char *f = "one\ntwo\n";
          buf_load(&b, f, strlen(f));
          CY_ASSERT_EQ(buf_nrows(&b), 2);
          buf_free(&b);
      }
      CY_TEST(render_expands_tabs) {
          erow r = { .chars = strdup("a\tb"), .len = 3 };
          row_render(&r);
          CY_ASSERT_EQ(r.rlen, 9);
          CY_ASSERT_STR(r.render, "a       b");
          row_free(&r);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-editor/editor
  cat > row.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "editor.h"

  #define TAB_STOP 8

  /* Expand the row's chars into render, turning each tab into spaces up to the next tab stop,
   * and give hl one byte per rendered byte, all HL_NORMAL until the highlighter runs. */
  void row_render(erow *r) {
      size_t tabs = 0;
      for (size_t i = 0; i < r->len; i++)
          if (r->chars[i] == '\t') tabs++;

      free(r->render);
      r->render = malloc(r->len + tabs * (TAB_STOP - 1) + 1);
      size_t k = 0;
      for (size_t i = 0; i < r->len; i++) {
          if (r->chars[i] == '\t') {
              r->render[k++] = ' ';
              while (k % TAB_STOP != 0) r->render[k++] = ' ';
          } else {
              r->render[k++] = r->chars[i];
          }
      }
      r->render[k] = '\0';
      r->rlen = k;

      free(r->hl);
      r->hl = malloc(k ? k : 1);
      memset(r->hl, HL_NORMAL, k);
  }

  /* A tab counts for one byte in chars but up to TAB_STOP columns on screen, so the cursor's
   * chars index and its screen column are not the same number once a line holds a tab. */
  size_t row_cx_to_rx(const erow *r, size_t cx) {
      size_t rx = 0;
      for (size_t i = 0; i < cx && i < r->len; i++) {
          if (r->chars[i] == '\t') rx += (TAB_STOP - 1) - (rx % TAB_STOP);
          rx++;
      }
      return rx;
  }

  void row_free(erow *r) {
      free(r->chars);
      free(r->render);
      free(r->hl);
      r->chars = r->render = nullptr;
      r->hl = nullptr;
      r->len = r->rlen = 0;
  }
  C
  cat > buffer.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "editor.h"

  buffer buf_new(void) {
      return (buffer){ .rows = nullptr, .nrows = 0, .cap = 0 };
  }

  void buf_free(buffer *b) {
      for (size_t i = 0; i < b->nrows; i++) row_free(&b->rows[i]);
      free(b->rows);
      *b = buf_new();
  }

  size_t buf_nrows(const buffer *b) { return b->nrows; }

  const char *buf_text(const buffer *b, size_t row) {
      return row < b->nrows ? b->rows[row].chars : nullptr;
  }

  size_t buf_len(const buffer *b, size_t row) {
      return row < b->nrows ? b->rows[row].len : 0;
  }

  void buf_insert_row(buffer *b, size_t at, const char *s, size_t len) {
      if (at > b->nrows) return;
      if (b->nrows == b->cap) {
          b->cap = b->cap ? b->cap * 2 : 8;
          b->rows = realloc(b->rows, b->cap * sizeof(erow));
      }
      memmove(&b->rows[at + 1], &b->rows[at], (b->nrows - at) * sizeof(erow));

      erow *r = &b->rows[at];
      r->len = len;
      r->chars = malloc(len + 1);
      memcpy(r->chars, s, len);
      r->chars[len] = '\0';
      r->render = nullptr;
      r->rlen = 0;
      r->hl = nullptr;
      row_render(r);

      b->nrows++;
  }

  void buf_delete_row(buffer *b, size_t at) {
      if (at >= b->nrows) return;
      row_free(&b->rows[at]);
      memmove(&b->rows[at], &b->rows[at + 1], (b->nrows - at - 1) * sizeof(erow));
      b->nrows--;
  }

  void buf_insert_char(buffer *b, size_t row, size_t col, int c) {
      /* TODO: insert byte c at index col of row, shifting the rest right; re-render. */
      (void)b; (void)row; (void)col; (void)c;
  }

  void buf_delete_char(buffer *b, size_t row, size_t col) {
      /* TODO: delete the byte at index col of row, shifting the rest left; re-render. */
      (void)b; (void)row; (void)col;
  }

  void buf_split_row(buffer *b, size_t row, size_t col) {
      /* TODO: split row at col: the tail becomes a new row after it, the head keeps col bytes. */
      (void)b; (void)row; (void)col;
  }

  void buf_join_row(buffer *b, size_t row) {
      /* TODO: append row+1 onto the end of row, then delete row+1. */
      (void)b; (void)row;
  }

  void buf_load(buffer *b, const char *data, size_t len) {
      buf_free(b);
      size_t start = 0;
      for (size_t i = 0; i < len; i++) {
          if (data[i] == '\n') {
              size_t l = i - start;
              if (l > 0 && data[start + l - 1] == '\r') l--;
              buf_insert_row(b, b->nrows, &data[start], l);
              start = i + 1;
          }
      }
      if (start < len) {
          size_t l = len - start;
          if (l > 0 && data[start + l - 1] == '\r') l--;
          buf_insert_row(b, b->nrows, &data[start], l);
      }
  }

  char *buf_to_text(const buffer *b, size_t *len_out) {
      size_t total = 0;
      for (size_t i = 0; i < b->nrows; i++) total += b->rows[i].len + 1;
      char *out = malloc(total ? total : 1);
      size_t k = 0;
      for (size_t i = 0; i < b->nrows; i++) {
          memcpy(&out[k], b->rows[i].chars, b->rows[i].len);
          k += b->rows[i].len;
          out[k++] = '\n';
      }
      if (len_out) *len_out = total;
      return out;
  }

  match buf_find(const buffer *b, const char *needle,
                 size_t from_row, size_t from_col, int dir) {
      /* TODO: find the next (dir >= 0) or previous (dir < 0) occurrence of needle, starting
       * from (from_row, from_col). Return {found,row,col}; {false,0,0} when there is none. */
      (void)b; (void)needle; (void)from_row; (void)from_col; (void)dir;
      return (match){ .found = false, .row = 0, .col = 0 };
  }
  C
  cy-build .
```

````mistakes
The `+ 1` in `row_render`'s `malloc` is the NUL terminator's room, and it is the easiest byte to
forget. Size the buffer to the rendered length alone, as line 15 of the finished `row.c` does
with `malloc(r->len + tabs * (TAB_STOP - 1))`, and the terminating `'\0'` lands one byte past the
allocation. Press Check, and the task's second check stops with this from `cy-test`, which
prints only the sanitizer's first and last lines:

```console
==75076==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1f8dde0035 at pc 0xaaaad779a558 bp 0xffffe005ce10 sp 0xffffe005ce00
SUMMARY: AddressSanitizer: heap-buffer-overflow row.c:25 in row_render
```

Line 25 is `r->render[k] = '\0';`. A C string is its bytes plus a trailing `'\0'`, so any buffer
that will hold a string of `n` visible bytes must be `n + 1` bytes long. The fix is the `+ 1` in
`malloc(r->len + tabs * (TAB_STOP - 1) + 1)`. The formula is the longest the rendered row can be,
and a row reaches it whenever every tab starts on a tab stop, which includes every row with no
tabs at all. So the very first plain line, `first`, trips the overflow. Only a row whose tabs all
start between tab stops renders shorter than the bound and would hide the missing byte.
````
