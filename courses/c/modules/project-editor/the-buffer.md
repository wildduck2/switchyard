---
id: the-buffer
title: "The buffer model"
summary: "Give the array-of-rows buffer the four edits every change is built from: insert and delete a byte, split a row at the cursor, and join a row onto the one before it, each producing exact text and staying sanitizer-clean."
minutes: 18
objectives:
  - Insert and delete a byte in a row, keeping it NUL-terminated
  - Split a row at a column into two rows, and join two rows into one
  - Re-point into the rows array after an insert that may reallocate it
sources:
  - title: "Build Your Own Text Editor: a text editor"
    url: https://viewsourcecode.org/snaptoken/kilo/05.aTextEditor.html
  - title: "cppreference: realloc"
    url: https://en.cppreference.com/w/c/memory/realloc
  - title: "Effective C, 2nd edition: dynamic memory"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "cppreference: memmove"
    url: https://en.cppreference.com/w/c/string/byte/memmove
    kind: reference
    note: Why overlapping copies inside a row need memmove, not memcpy.
---

The buffer can load and draw a file, but it cannot change one. Every edit a text editor makes,
typing a letter, pressing Backspace, pressing Enter, deleting a line break, is one of four
operations on the array of rows. This lesson writes those four, and they are the piece the rest
of the editor is built on, so they are tested exactly. Typing and saving come next lesson, and
here the job is the model, provable on its own.

## Four edits, and why just four

Any change to the text is one of these:

```text
buf_insert_char(b, row, col, c)   put byte c at index col of a row
buf_delete_char(b, row, col)      remove the byte at index col of a row
buf_split_row(b, row, col)        break a row at col: tail becomes a new row below
buf_join_row(b, row)              append row+1 onto the end of row
```

Typing a letter is `buf_insert_char`. Pressing Enter is `buf_split_row`. Backspace in the middle
of a line is `buf_delete_char`, and Backspace at the start of a line is `buf_join_row` with the
row above. Every higher-level action decomposes into these, which is why the undo lesson can
record and reverse edits by remembering only which of the four happened and where.

## Growing a row in place

Inserting a byte makes a row one longer, so its `chars` must grow, and the bytes after the
insertion point, including the terminating `'\0'`, must shift right. `realloc` resizes the
block, and `memmove`, not `memcpy`, does the shift, because source and destination overlap. The
finished `buffer.c` has:

```c
void buf_insert_char(buffer *b, size_t row, size_t col, int c) {
    if (row >= b->nrows) return;
    erow *r = &b->rows[row];
    if (col > r->len) col = r->len;
    r->chars = realloc(r->chars, r->len + 2);                     /* +1 new byte, +1 NUL */
    memmove(&r->chars[col + 1], &r->chars[col], r->len - col + 1); /* move the NUL too */
    r->chars[col] = (char)c;
    r->len++;
    row_render(r);
}
```

The `r->len - col + 1` is deliberate. It moves the bytes from `col` to the end and the `'\0'`,
so the row stays terminated without a separate store. Deleting is the mirror image, a `memmove`
of the tail and its `'\0'` left by one and a drop in `len`. Both re-render the row at the end,
because `render` and the highlight array depend on `chars`.

## Splitting and joining rows

`buf_split_row` is Enter. The bytes from the cursor to the end of the row become a brand-new row
inserted just below, and the current row is truncated to the cursor:

```c
void buf_split_row(buffer *b, size_t row, size_t col) {
    if (row >= b->nrows) return;
    erow *r = &b->rows[row];
    if (col > r->len) col = r->len;
    buf_insert_row(b, row + 1, &r->chars[col], r->len - col);
    r = &b->rows[row];   /* insert_row may have moved the array; re-point before using r */
    r->len = col;
    r->chars[col] = '\0';
    row_render(r);
}
```

That second assignment of `r` is the subtle line of the lesson, and the Mistakes box below is
about what happens without it. `buf_join_row` is the reverse. It `realloc`s the first row to hold
both, copies the second onto its end, and deletes the second row.

## Proving the edits

The four edits act only on the buffer, so the task's second check drives them through
`cy-test`, with a test of its own on standard input, and checks the resulting text byte for
byte, under the sanitizers. When it passes, `cy-test` prints `ok`. Behind that `ok`, inserting a
space into `"helloworld"` at index 5 gives `"hello world"`, deleting it gives `"helloworld"`
back, splitting `"hello world"` at 5 yields `"hello"` and `" world"`, and joining them returns
`"hello world"`. The check also splits a row in a buffer whose rows array is full, for the
reason the Mistakes box shows. Exact text, no leaks, no overflow.

```quiz
id: memmove-not-memcpy
question: Why does `buf_insert_char` shift the tail of the row with `memmove` rather than `memcpy`?
options:
  - text: The source and destination ranges overlap, and `memcpy`'s behaviour is undefined when they do, while `memmove` handles the overlap.
    correct: true
    why: Shifting bytes up by one within the same buffer overlaps, which is exactly what memmove is specified for.
  - text: '`memmove` is faster than `memcpy` for small rows.'
    why: If anything memcpy is as fast or faster, and correctness with overlap is the reason, not speed.
  - text: '`memcpy` cannot copy a NUL byte.'
    why: Both copy arbitrary bytes including NUL, and the issue is overlap.
  - text: '`memmove` resizes the buffer as it copies.'
    why: Neither resizes, because `realloc` already grew the block. memmove only moves bytes.
explain: Inserting shifts bytes up by one within the same allocation, so the ranges overlap. `memcpy` is undefined on overlapping ranges, and `memmove` is defined to copy as if through a temporary, so it is correct here.
```

```quiz
id: split-trace
question: "A buffer holds one row `hello world`. After `buf_split_row(b, 0, 5)`, what does the buffer contain?"
options:
  - text: 'Two rows, `hello` and ` world`.'
    correct: true
    why: The tail from index 5, a space then "world", becomes a new row, and the first row keeps the 5 bytes before it.
  - text: 'Two rows, `hello ` and `world`.'
    why: The split is at index 5, which is the space, so the space goes with the tail.
  - text: 'One row, `helloworld` with the space removed.'
    why: Splitting does not delete the byte at col. It moves the tail, including that byte, to a new row.
  - text: 'Two rows, `world` and `hello`.'
    why: The new row goes below and holds the tail, and the head keeps the leading bytes, in order.
explain: '`buf_split_row(b, 0, 5)` moves the bytes from index 5 to the end, `" world"`, into a new row below, and truncates the first row to its first 5 bytes, `"hello"`.'
```

## Write the four edits

```task
id: edit-primitives
title: Insert, delete, split and join
goal: |
  In the project's `buffer.c`, the four editing primitives are stubs that do nothing. Implement
  `buf_insert_char`, `buf_delete_char`, `buf_split_row` and `buf_join_row` so they change the
  text exactly and keep each row NUL-terminated and re-rendered. The hidden test inserts,
  deletes, splits and joins and checks the resulting strings.
hints:
  - "To insert, `realloc` to `len + 2`, `memmove` the tail plus its NUL up by one, store the byte, bump `len`, and re-render."
  - "To split, insert the tail as a new row first, then point `r` into `b->rows` again before truncating the head."
  - "To join, `realloc` the first row to hold both, copy the second onto its end, re-render, then delete the second."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/the-buffer.sh
  prepare_the_buffer
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: insert, delete, split and join produce exact text
    run: |
      cy-test /home/learner/lab/project-editor/editor <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "editor.h"
      CY_TEST(insert_and_delete) {
          buffer b = buf_new();
          buf_insert_row(&b, 0, "helloworld", 10);
          buf_insert_char(&b, 0, 5, ' ');
          CY_ASSERT_STR(buf_text(&b, 0), "hello world");
          buf_delete_char(&b, 0, 5);
          CY_ASSERT_STR(buf_text(&b, 0), "helloworld");
          buf_free(&b);
      }
      CY_TEST(split_and_join) {
          buffer b = buf_new();
          buf_insert_row(&b, 0, "hello world", 11);
          buf_split_row(&b, 0, 5);
          CY_ASSERT_EQ(buf_nrows(&b), 2);
          CY_ASSERT_STR(buf_text(&b, 0), "hello");
          CY_ASSERT_STR(buf_text(&b, 1), " world");
          buf_join_row(&b, 0);
          CY_ASSERT_EQ(buf_nrows(&b), 1);
          CY_ASSERT_STR(buf_text(&b, 0), "hello world");
          buf_free(&b);
      }
      CY_TEST(split_a_full_buffer) {
          buffer b = buf_new();
          for (int i = 0; i < 8; i++)
              buf_insert_row(&b, (size_t)i, "hello world", 11);
          buf_split_row(&b, 0, 5);
          CY_ASSERT_STR(buf_text(&b, 0), "hello");
          CY_ASSERT_STR(buf_text(&b, 1), " world");
          buf_free(&b);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-editor/editor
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
      if (row >= b->nrows) return;
      erow *r = &b->rows[row];
      if (col > r->len) col = r->len;
      r->chars = realloc(r->chars, r->len + 2);
      memmove(&r->chars[col + 1], &r->chars[col], r->len - col + 1);   /* move the NUL too */
      r->chars[col] = (char)c;
      r->len++;
      row_render(r);
  }

  void buf_delete_char(buffer *b, size_t row, size_t col) {
      if (row >= b->nrows) return;
      erow *r = &b->rows[row];
      if (col >= r->len) return;
      memmove(&r->chars[col], &r->chars[col + 1], r->len - col);       /* move the NUL too */
      r->len--;
      row_render(r);
  }

  void buf_split_row(buffer *b, size_t row, size_t col) {
      if (row >= b->nrows) return;
      erow *r = &b->rows[row];
      if (col > r->len) col = r->len;
      buf_insert_row(b, row + 1, &r->chars[col], r->len - col);
      r = &b->rows[row];   /* insert_row may have moved the array */
      r->len = col;
      r->chars[col] = '\0';
      row_render(r);
  }

  void buf_join_row(buffer *b, size_t row) {
      if (row + 1 >= b->nrows) return;
      erow *r = &b->rows[row];
      erow *n = &b->rows[row + 1];
      r->chars = realloc(r->chars, r->len + n->len + 1);
      memcpy(&r->chars[r->len], n->chars, n->len);
      r->len += n->len;
      r->chars[r->len] = '\0';
      row_render(r);
      buf_delete_row(b, row + 1);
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
`buf_split_row` holds a pointer `r` into the rows array, then calls `buf_insert_row`, which may
`realloc` that array to make room and move it elsewhere. Delete line 78 of the finished
`buffer.c`, the `r = &b->rows[row];`, and the old `r` is used afterwards, writing through a
pointer to freed memory. The array starts with room for 8 rows and doubles when full, so the bug
only shows when the array is full. This test, fed to `cy-test` the way the checks feed theirs,
fills it first:

```console
$ cy-test . <<'T'
#include <cy/assert.h>
#include "editor.h"
CY_TEST(split_a_full_buffer) {
    buffer b = buf_new();
    for (int i = 0; i < 8; i++)                  /* 8 rows: the array's first capacity, now full */
        buf_insert_row(&b, (size_t)i, "hello world", 11);
    buf_split_row(&b, 0, 5);                     /* the insert must grow the array and move it */
    CY_ASSERT_STR(buf_text(&b, 0), "hello");
    buf_free(&b);
}
T
==75626==ERROR: AddressSanitizer: heap-use-after-free on address 0xfd1f80be0048 at pc 0xaaaadf61bd4c bp 0xffffd26d27a0 sp 0xffffd26d2790
SUMMARY: AddressSanitizer: heap-use-after-free buffer.c:78 in buf_split_row
```

Line 78 is now `r->len = col;`, run after the insert, and `cy-test` prints only the sanitizer's
first and last lines. With one row in the buffer the same broken code passes, because the array
has room and does not move, which is why the task's check splits a full buffer too. The rule is
general. Any pointer into a container that might reallocate is stale the moment you grow the
container, so compute it again. The one-line fix is `r = &b->rows[row];` after `buf_insert_row`
returns, before touching `r` again.
````
