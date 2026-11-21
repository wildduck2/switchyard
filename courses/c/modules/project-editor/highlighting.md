---
id: highlighting
title: "Syntax highlighting"
summary: "Classify each byte of a row as a number, string, comment or keyword, threading block-comment state from one row to the next, so the editor can paint C source in colour."
minutes: 18
objectives:
  - Classify a rendered row into highlight spans for C source
  - Recognise numbers, strings, line and block comments, and keywords
  - Carry block-comment state across rows with an in and out parameter
sources:
  - title: "Build Your Own Text Editor: syntax highlighting"
    url: https://viewsourcecode.org/snaptoken/kilo/07.syntaxHighlighting.html
  - title: "cppreference: character classification"
    url: https://en.cppreference.com/w/c/string/byte
  - title: "N3220: the C grammar for tokens"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "ANSI color escape sequences"
    url: https://en.wikipedia.org/wiki/ANSI_escape_code
    kind: article
    note: How the editor turns a highlight code into a colour on the terminal.
---

Syntax highlighting is a classification problem. For each byte the screen draws, decide whether
it is part of a number, a string, a comment, a keyword, or none of those, and colour it to match.
The colouring is one line in the draw loop, mapping a code to an ANSI colour. The thinking is
`hl_row`, which looks at a rendered row and fills a parallel array of codes, one per byte. Its
result depends only on the row and a little state from the row above, so it is tested by the
exact codes it produces.

## A code per rendered byte

Each row already carries `render`, its drawn bytes, and `hl`, one byte per rendered byte, all
normal until now. The codes are a small enum in `editor.h`, and `hl_row` fills `hl`:

```c
typedef enum {
    HL_NORMAL = 0, HL_NUMBER, HL_STRING, HL_COMMENT, HL_KEYWORD,
} hl_kind;

int hl_row(erow *r, int in_comment);
```

The scan walks `render` left to right, deciding each byte from the one rule that applies. A run
of digits, and a `.` inside one, is `HL_NUMBER`, text between matching `"` or `'` quotes is
`HL_STRING`, `//` to end of line and `/* ... */` are `HL_COMMENT`, and a word that matches the
keyword list is `HL_KEYWORD`. A *separator*, whitespace or punctuation, marks where one token
ends, so a keyword or number is only recognised when a separator, or the start of the line,
comes right before it, and `int` inside `print` is not mistaken for the keyword.

## Comments that cross rows

A `/* ... */` comment can open on one row and close on another, so a single row cannot be
classified in isolation. `hl_row` takes `in_comment`, whether the row begins inside a block
comment, and returns whether it ends inside one. The draw loop threads that return value into
the next row's call, so an open comment colours every row until its `*/`:

```c
int in_comment = 0;
for (each visible row) {
    in_comment = hl_row(&row, in_comment);   /* out of one row is into the next */
    /* ... draw render, colouring each byte by its hl code ... */
}
```

Inside the scan, a string also tracks an escape. A backslash inside `"..."` protects the next
byte, so `"\""` is one string, and the second quote does not close it. That lookahead touches
`i + 1`, which is the one place the scan must not step past the end of the row, and the Mistakes
box is about exactly that.

## Classifying a row exactly

`hl_row` writes codes into `hl`, so the task's second check reads them back for known lines,
with a test it feeds to `cy-test`, which prints `ok` when it passes. Behind that `ok`, in
`int x = 42; // hi`, bytes 0 and 2, the `int`, are `HL_KEYWORD`, byte 4, the `x`, is
`HL_NORMAL`, byte 8, the `4`, is `HL_NUMBER`, and byte 12 onward, the `//` comment, is
`HL_COMMENT`. In `s = "hi"; /* c */`, the quote at byte 4 is `HL_STRING`, the `/` at byte 10
opens an `HL_COMMENT`, and the row ends with the block closed, so the returned state is 0. The
check also classifies a row that ends in the middle of a string, for the reason the Mistakes box
shows.

```quiz
id: in-comment-thread
question: Why does `hl_row` take an `in_comment` argument and return an updated one, instead of classifying each row on its own?
options:
  - text: A block comment can open on one row and close on another, so a row's colouring depends on whether an earlier row left a comment open.
    correct: true
    why: With the state threaded in and out, an open `/*` colours every following row until its `*/`.
  - text: It makes the function faster by caching results.
    why: It is about correctness across rows, and nothing is cached.
  - text: Strings also span multiple rows and need the same flag.
    why: In this editor a string ends at the row's end, and the cross-row state is for block comments.
  - text: The terminal needs the previous row's colour to draw the next one.
    why: The terminal draws each byte's colour independently, and the state is about where comments start and end.
explain: 'A `/* ... */` comment may not close on the row it opens. `hl_row` receives whether the row starts inside a comment and reports whether it ends inside one, and the draw loop passes that from each row to the next.'
```

```quiz
id: separator-keyword
question: Why does the highlighter only treat a word as a keyword when a separator comes just before it?
options:
  - text: So a keyword embedded in a longer identifier, the `int` in `print`, is not highlighted as a keyword.
    correct: true
    why: Requiring a separator before the word means only whole tokens match, not substrings inside identifiers.
  - text: Because keywords always follow a space in C.
    why: Keywords can follow punctuation like `(` too, and a separator is whitespace or punctuation, not only a space.
  - text: To make the scan skip comments.
    why: Comments are handled by their own rules, and the separator check is about token boundaries.
  - text: Because `strncmp` needs a separator to compare.
    why: '`strncmp` compares bytes regardless, and the separator rule is about matching whole words only.'
explain: 'A keyword is a whole token. Requiring a separator, or the line start, immediately before it means `int` is a keyword on its own but not inside `printf` or `sprint`, where the preceding byte is a letter.'
```

## Write the highlighter

```task
id: hl-row
title: Classify a row into spans
goal: |
  In the project's `highlight.c`, `hl_row` is a stub that leaves every byte normal. Implement it
  for C source. Mark digit runs, and a `.` within one, as `HL_NUMBER`, `"..."` and `'...'` as
  `HL_STRING`, where a backslash escapes the next byte, `//` to end of line and `/* ... */` as
  `HL_COMMENT`, and words in the keyword list as `HL_KEYWORD`, each recognised only after a
  separator. Thread `in_comment` in and return whether the row ends inside a block comment.
hints:
  - "Track `prev_sep`, where the start of the line counts, and for numbers and keywords only start a token after a separator."
  - "For `/* ... */`, set `in_comment` when you see `/*`, look for `*/` to clear it while in a comment, and return the final state."
  - "Guard every lookahead: check `i + 1 < n` before reading `s[i + 1]`, so a row ending in `\\`, `/` or `*` is safe."
folder: /home/learner/lab/project-editor/editor
setup: |
  @include shared/highlighting.sh
  prepare_highlighting
checks:
  - name: the build is clean
    run: cy-build /home/learner/lab/project-editor/editor
    expect: ok
  - name: numbers, strings, comments and keywords are classified
    run: |
      cy-test /home/learner/lab/project-editor/editor <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include <stdlib.h>
      #include "editor.h"
      CY_TEST(keyword_number_comment) {
          erow r = { .chars = strdup("int x = 42; // hi"), .len = 17 };
          row_render(&r);
          hl_row(&r, 0);
          CY_ASSERT_EQ(r.hl[0], HL_KEYWORD);
          CY_ASSERT_EQ(r.hl[2], HL_KEYWORD);
          CY_ASSERT_EQ(r.hl[4], HL_NORMAL);
          CY_ASSERT_EQ(r.hl[8], HL_NUMBER);
          CY_ASSERT_EQ(r.hl[12], HL_COMMENT);
          row_free(&r);
      }
      CY_TEST(string_and_block) {
          erow r = { .chars = strdup("s = \"hi\"; /* c */"), .len = 17 };
          row_render(&r);
          int oc = hl_row(&r, 0);
          CY_ASSERT_EQ(r.hl[4], HL_STRING);
          CY_ASSERT_EQ(r.hl[10], HL_COMMENT);
          CY_ASSERT_EQ(oc, 0);
          row_free(&r);
      }
      CY_TEST(row_ends_in_a_backslash) {
          erow r = { .len = 6, .chars = strdup("x = \"\\") };
          row_render(&r);
          hl_row(&r, 0);
          CY_ASSERT_EQ(r.hl[4], HL_STRING);
          CY_ASSERT_EQ(r.hl[5], HL_STRING);
          row_free(&r);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-editor/editor
  cat > highlight.c <<'C'
  #include <ctype.h>
  #include <string.h>
  #include "editor.h"

  /* A small C keyword set, enough to colour real source. The list ends at nullptr. */
  static const char *keywords[] = {
      "auto", "break", "case", "char", "const", "continue", "default", "do", "double",
      "else", "enum", "extern", "float", "for", "goto", "if", "inline", "int", "long",
      "register", "restrict", "return", "short", "signed", "sizeof", "static", "struct",
      "switch", "typedef", "union", "unsigned", "void", "volatile", "while",
      "bool", "true", "false", "nullptr", "size_t", nullptr
  };

  /* A separator is where one token ends and another begins: a keyword or number is only
   * recognised when a separator (or the start of the line) comes just before it. */
  static int is_sep(int c) {
      return c == '\0' || isspace(c) || strchr(",.()+-/*=~%<>[]{};:&|!?^", c) != nullptr;
  }

  int hl_row(erow *r, int in_comment) {
      unsigned char *hl = r->hl;
      const char   *s = r->render;
      size_t         n = r->rlen;
      if (!hl) return in_comment;

      int    prev_sep = 1;      /* the start of a line counts as a separator */
      int    in_string = 0;
      char   quote = 0;
      size_t i = 0;

      while (i < n) {
          unsigned char c = (unsigned char)s[i];
          unsigned char prev_hl = (i > 0) ? hl[i - 1] : HL_NORMAL;

          if (in_comment) {
              hl[i] = HL_COMMENT;
              if (c == '*' && i + 1 < n && s[i + 1] == '/') {
                  hl[i + 1] = HL_COMMENT;
                  i += 2;
                  in_comment = 0;
                  prev_sep = 1;
              } else {
                  i++;
              }
              continue;
          }

          if (in_string) {
              hl[i] = HL_STRING;
              if (c == '\\' && i + 1 < n) { hl[i + 1] = HL_STRING; i += 2; continue; }
              if (c == quote) in_string = 0;
              i++;
              prev_sep = 1;
              continue;
          }

          if (c == '/' && i + 1 < n && s[i + 1] == '/') {   /* line comment to end of row */
              memset(&hl[i], HL_COMMENT, n - i);
              break;
          }
          if (c == '/' && i + 1 < n && s[i + 1] == '*') {   /* block comment opens */
              hl[i] = HL_COMMENT;
              hl[i + 1] = HL_COMMENT;
              i += 2;
              in_comment = 1;
              continue;
          }
          if (c == '"' || c == '\'') {
              in_string = 1;
              quote = (char)c;
              hl[i] = HL_STRING;
              i++;
              prev_sep = 0;
              continue;
          }
          if (isdigit(c) && (prev_sep || prev_hl == HL_NUMBER)) {
              hl[i] = HL_NUMBER;
              i++;
              prev_sep = 0;
              continue;
          }
          if (c == '.' && prev_hl == HL_NUMBER) {   /* the dot in 3.14 */
              hl[i] = HL_NUMBER;
              i++;
              prev_sep = 0;
              continue;
          }
          if (prev_sep && !is_sep(c)) {             /* a word: keyword or not */
              size_t j = i;
              while (j < n && !is_sep((unsigned char)s[j])) j++;
              size_t wlen = j - i;
              for (int k = 0; keywords[k]; k++) {
                  if (strlen(keywords[k]) == wlen && strncmp(&s[i], keywords[k], wlen) == 0) {
                      memset(&hl[i], HL_KEYWORD, wlen);
                      break;
                  }
              }
              i = j;
              prev_sep = (i < n) ? is_sep((unsigned char)s[i]) : 1;
              continue;
          }

          prev_sep = is_sep(c);
          i++;
      }

      return in_comment;
  }
  C
  cy-build .
```

````mistakes
The string scan handles a backslash escape by marking the byte after it as well. Line 50 of the
finished `highlight.c` is that escape case,
`if (c == '\\' && i + 1 < n) { hl[i + 1] = HL_STRING; i += 2; continue; }`. Drop the
`&& i + 1 < n` and feed it a row that ends in a backslash, an unterminated string, and the write
to `hl[i + 1]` lands one byte past the highlight array. This test builds the 6-byte row
`x = "\`:

```console
$ cy-test . <<'T'
#include <cy/assert.h>
#include <string.h>
#include "editor.h"
CY_TEST(row_ends_in_a_backslash) {
    erow r = { .len = 6, .chars = strdup("x = \"\\") };   /* the row  x = "\  ends mid-string */
    row_render(&r);
    hl_row(&r, 0);
    CY_ASSERT_EQ(r.hl[4], HL_STRING);
    CY_ASSERT_EQ(r.hl[5], HL_STRING);
    row_free(&r);
}
T
==78256==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1fb8de0056 at pc 0xaaaacbac2298 bp 0xfffff6939470 sp 0xfffff6939460
SUMMARY: AddressSanitizer: heap-buffer-overflow highlight.c:50 in hl_row
```

The `hl` array is exactly `rlen` bytes, so writing `hl[i + 1]` when `i` is the last byte runs off
the end. With the guard in place the same test prints `ok`. Every lookahead in a scanner needs a
bounds check, so read `s[i + 1]` or write `hl[i + 1]` only after confirming `i + 1 < n`. The
malformed input that trips it, a line ending in `\`, is exactly the kind a real file contains,
and none of the other test lines ends that way.
````
