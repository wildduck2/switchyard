---
id: search
title: "Search"
summary: "Find text in the buffer: a search that finds the next or previous match from a position, wired to an incremental search box that jumps the cursor as you type."
minutes: 16
objectives:
  - Find the next or previous occurrence of a string from a position
  - Return an exact match position the editor can jump to
  - Drive the search function from an incremental search prompt
sources:
  - title: "Build Your Own Text Editor: search"
    url: https://viewsourcecode.org/snaptoken/kilo/06.search.html
  - title: "cppreference: strstr"
    url: https://en.cppreference.com/w/c/string/byte/strstr
  - title: "Effective C, 2nd edition: strings"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "strstr(3) manual page"
    url: https://man7.org/linux/man-pages/man3/strstr.3.html
    kind: reference
    note: The standard substring search the row scan is built on.
---

An editor that can only move a line at a time is slow to use. Search jumps the cursor to the next
place a string appears. The screen part, a prompt that updates as you type, is a few lines in
`main.c`, and the part worth testing is `buf_find`, which answers "where is the next or previous
match from here?" exactly. That is this lesson's work, a search over the array of rows that
returns a position, forward or backward, and never reads past a row.

## A match is a position

`buf_find` takes the buffer, the string to find, a starting row and column, and a direction, and
returns a small struct:

```c
typedef struct {
    bool   found;
    size_t row;
    size_t col;
} match;

match buf_find(const buffer *b, const char *needle,
               size_t from_row, size_t from_col, int dir);
```

Forward, it scans from `from_col` on `from_row`, then each later row from its start, and returns
the first hit. Each row is a NUL-terminated C string, so a row scan is one `strstr`. In outline:

```c
if (dir >= 0) {
    for (size_t row = from_row; row < b->nrows; row++) {
        const char *s = b->rows[row].chars;
        size_t start = (row == from_row) ? from_col : 0;
        if (start > b->rows[row].len) start = b->rows[row].len;   /* never scan past the row */
        const char *hit = strstr(s + start, needle);
        if (hit) return (match){ .found = true, .row = row, .col = (size_t)(hit - s) };
    }
}
```

The clamp `if (start > len) start = len` is load-bearing. A caller may ask to search from a
column past the end of a shorter row, because the cursor was further right on a longer line, and
`s + start` would otherwise point outside the row's allocation. Backward search is the mirror. It
walks rows toward the top and, within each, takes the last match before the limit column.

## Incremental search on screen

`main.c` reads the query a byte at a time on the message line, and after each keystroke calls
`buf_find` from the last match and jumps the cursor to the result. The arrow keys repeat the
search forward or backward, and Escape restores the cursor to where it started. With the task
below finished, open the opening-files lesson's `sample.c` the same way as there, press Ctrl-F
and type `vowels`, and the search lands on the first occurrence as you type:

```console
$ ~/lab/project-editor/editor/prog sample.c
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
~
~
sample.c - 17 lines                                                         3/17
Search: vowels (arrows, ESC to cancel)
```

The status line shows `3/17`, the cursor on line 3, where the comment `count the vowels` sits, the
first match in the file. The view scrolled too. On a match, `main.c` sets the row offset past the
end of the file, and the next `scroll()` pulls it back to the cursor's row, which leaves the
matching line at the top of the window. Pressing the right arrow would move to the next match,
and Escape would put the cursor and the view back where they were.

## Finding the exact position

`buf_find` depends only on the buffer, so the task's second check pins the row and column it
returns, in both directions, with a test it feeds to `cy-test`, which prints `ok` when it passes.
Behind that `ok`, in `"the cat\nsat on the mat\n"`, searching forward for `the` from row 0
column 1 skips the `the` at the very start and finds the one on row 1 at column 7, searching
backward from row 1 column 7 finds the first `the` at row 0 column 0, and `zzz` is not found.
The check also searches from a column past the end of a short row, for the reason the Mistakes
box shows.

```quiz
id: find-clamp
question: Why does `buf_find` clamp `start` to the row's length before calling `strstr(s + start, ...)`?
options:
  - text: The cursor may be at a column past the end of a shorter row, and `s + start` past the row's bytes would read outside the allocation.
    correct: true
    why: A position valid on a long line can exceed a shorter line's length, and clamping keeps the scan pointer inside the row.
  - text: '`strstr` cannot search an empty string.'
    why: '`strstr` handles an empty remainder fine, and the clamp is about not pointing past the allocation.'
  - text: It makes the search case-insensitive.
    why: Clamping has nothing to do with case. It is a bounds guard.
  - text: Without it the search would be too slow.
    why: It is a guard against reading out of bounds, for correctness and safety, and speed does not come into it.
explain: 'The starting column comes from the cursor, which can sit past the end of a shorter row. `s + start` would then point beyond the row''s bytes, so clamping `start` to the row length keeps `strstr` inside the allocation.'
```

```quiz
id: find-forward-trace
question: "In `\"the cat\\nsat on the mat\\n\"`, what does `buf_find(b, \"the\", 0, 1, FIND_FORWARD)` return?"
options:
  - text: 'found, row 1, column 7.'
    correct: true
    why: Starting at column 1 skips the `the` at row 0 column 0, and the next `the` is on row 1 at column 7.
  - text: 'found, row 0, column 0.'
    why: The search starts at column 1, past that match, so it is not returned.
  - text: 'found, row 1, column 11.'
    why: '`the` in "sat on the mat" begins at index 7, counting the spaces, and 11 is the start of "mat".'
  - text: not found.
    why: There is a later `the` on row 1, so the search succeeds.
explain: 'From row 0 column 1 the first `the`, at column 0, is behind the start, so the scan moves on and finds `the` on row 1. In "sat on the mat" it begins at index 7.'
```

## Write the search

```task
id: buf-find
title: Find the next and previous match
goal: |
  In the project's `buffer.c`, `buf_find` is a stub that always returns not-found. Implement it.
  Forward, with `dir >= 0`, scan from `from_col` on `from_row`, then later rows from column 0,
  and return the first match as `{found, row, col}`. Backward, with `dir < 0`, walk rows from
  `from_row` down to 0 and return the last match before the limit column. Clamp the starting
  column to the row length so the scan never reads past a row.
hints:
  - "A row is a NUL-terminated string, so `strstr(s + start, needle)` finds the next hit, and the column is `hit - s`."
  - "Going forward, `start` is `from_col` on the first row and 0 on the rest, clamped to the row's length first."
  - "Return `{ .found = false }` when no row matches, and when the needle is empty or the buffer has no rows."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/search.sh
  prepare_search
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: search finds the right positions forward and backward
    run: |
      cy-test /home/learner/lab/project-editor/editor <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "editor.h"
      CY_TEST(find_forward) {
          buffer b = buf_new();
          const char *f = "the cat\nsat on the mat\n";
          buf_load(&b, f, strlen(f));
          match m = buf_find(&b, "the", 0, 1, FIND_FORWARD);
          CY_ASSERT(m.found); CY_ASSERT_EQ(m.row, 1); CY_ASSERT_EQ(m.col, 7);
          m = buf_find(&b, "zzz", 0, 0, FIND_FORWARD);
          CY_ASSERT(!m.found);
          buf_free(&b);
      }
      CY_TEST(find_backward) {
          buffer b = buf_new();
          const char *f = "the cat\nsat on the mat\n";
          buf_load(&b, f, strlen(f));
          match m = buf_find(&b, "the", 1, 7, FIND_BACKWARD);
          CY_ASSERT(m.found); CY_ASSERT_EQ(m.row, 0); CY_ASSERT_EQ(m.col, 0);
          buf_free(&b);
      }
      CY_TEST(find_from_past_a_short_row) {
          buffer b = buf_new();
          const char *f = "ab\nlonger line ab\n";
          buf_load(&b, f, strlen(f));
          match m = buf_find(&b, "ab", 0, 10, FIND_FORWARD);
          CY_ASSERT(m.found); CY_ASSERT_EQ(m.row, 1); CY_ASSERT_EQ(m.col, 12);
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
      if (needle[0] == '\0' || b->nrows == 0)
          return (match){ .found = false, .row = 0, .col = 0 };

      if (dir >= 0) {
          for (size_t row = from_row; row < b->nrows; row++) {
              const char *s = b->rows[row].chars;
              size_t start = (row == from_row) ? from_col : 0;
              if (start > b->rows[row].len) start = b->rows[row].len;
              const char *hit = strstr(s + start, needle);
              if (hit) return (match){ .found = true, .row = row, .col = (size_t)(hit - s) };
          }
      } else {
          for (size_t row = from_row + 1; row-- > 0; ) {
              const char *s = b->rows[row].chars;
              size_t limit = (row == from_row) ? from_col : b->rows[row].len + 1;
              const char *best = nullptr;
              for (const char *p = s; (p = strstr(p, needle)); p++) {
                  if ((size_t)(p - s) < limit) best = p;
                  else break;
              }
              if (best) return (match){ .found = true, .row = row, .col = (size_t)(best - s) };
          }
      }
      return (match){ .found = false, .row = 0, .col = 0 };
  }
  C
  cy-build .
```

````mistakes
Drop the clamp, line 137 of the finished `buffer.c`, and search from a column past a short row's
end, and `strstr` is handed a pointer past the row's bytes. This test searches a 2-byte row from
column 10:

```console
$ cy-test . <<'T'
#include <cy/assert.h>
#include <string.h>
#include "editor.h"
CY_TEST(find_from_past_a_short_row) {
    buffer b = buf_new();
    const char *f = "ab\nlonger line ab\n";
    buf_load(&b, f, strlen(f));
    match m = buf_find(&b, "ab", 0, 10, FIND_FORWARD);   /* column 10 on a 2-byte row */
    CY_ASSERT(m.found); CY_ASSERT_EQ(m.row, 1); CY_ASSERT_EQ(m.col, 12);
    buf_free(&b);
}
T
==77547==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1f817e001a at pc 0xffff831eeedc bp 0xffffeb8539f0 sp 0xffffeb8531d0
SUMMARY: AddressSanitizer: heap-buffer-overflow buffer.c:138 in buf_find
```

Line 138 is the `strstr(s + start, needle)` call. In the editor, `from_col` comes from the cursor,
which can be sitting far to the right on a longer line before the search moves to a shorter one,
so `start` exceeds that row's length and `s + start` runs off the end. The searches in the
other tests all start inside their rows, so without this case the missing clamp passes them. A position that is valid on one row is not valid on
another; the one-line clamp `if (start > len) start = len` keeps every scan inside its row.
````
