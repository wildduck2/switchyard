---
id: lexing
title: "Lexing"
summary: "Turn source text into a stream of tokens, each with its kind, its slice of the source and its line and column, by hand and without copying a byte."
minutes: 18
objectives:
  - Describe a token as a kind plus a view into the source, with a line and column
  - Write a lexer that scans numbers, identifiers and punctuation one byte at a time
  - Report a bad character as a token and keep lexing, and keep the source alive as long as its tokens
sources:
  - title: "Crafting Interpreters: Scanning"
    url: https://craftinginterpreters.com/scanning.html
  - title: "Modern C, 3rd edition: Pointers and strings"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "strtod(3)"
    url: https://man7.org/linux/man-pages/man3/strtod.3.html
resources:
  - title: "Crafting Interpreters: A Map of the Territory"
    url: https://craftinginterpreters.com/a-map-of-the-territory.html
    kind: book
    note: Where lexing sits among the stages of a language implementation.
  - title: "GCC: Warning options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
    kind: docs
    note: Where -Wswitch and the rest of the -Wall set are defined.
---

Every program that reads text with structure has the same first problem: a string like
`rate * (1 + 0.05) ^ 2` is a run of bytes, and nothing in C knows that `0.05` is one number
or that `(` is punctuation. A config loader, a query language, a JSON reader, a compiler: all of
them begin by cutting the bytes into pieces. That step is **lexing** (or scanning, or
tokenizing), and the pieces are **tokens**. This module builds a parser by hand, and the lexer
is its bottom layer. It is also the first place C's lack of a string type shows: a token has to
point at text it does not own.

## What a token is

A token is a small record: what kind of thing it is, which bytes of the source it covers, and
where those bytes are. The lexer turns the input into a stream of them, and the parser later
asks for one at a time.

```text
source:   rate * (1 + 0.05) ^ 2

tokens:   IDENT  STAR  LPAREN  NUMBER  PLUS  NUMBER  RPAREN  CARET  NUMBER  EOF
text:     rate   *     (       1       +     0.05    )       ^      2
column:   1      6     8       9       11    13      17      19     21      22
```

Whitespace is consumed and never becomes a token. The stream ends with an **EOF** token, so the
parser never has to ask "is there another token?" separately from "what is it?". The record
looks like this in C:

```c
typedef struct {
    tok_kind    kind;    /* TOK_NUMBER, TOK_PLUS, ... */
    const char *start;   /* points into the source; the text is not copied */
    size_t      len;
    int         line;    /* 1-based */
    int         col;     /* 1-based, counted in bytes */
    double      number;  /* the value, for TOK_NUMBER */
} token;
```

The important field is `start`. A token does not hold a copy of `rate`; it holds a pointer to
the `r` in the original buffer and a length of 4. That is a **view** (sometimes called a slice
or a string view): a pointer and a length, with no NUL terminator, because it points into the
middle of a longer string. Views make the lexer allocate nothing, which is why it can run over
a megabyte of source without a single `malloc`. The cost is a lifetime rule, which the mistakes
section at the end of this lesson shows failing.

## The lexer is a cursor

The lexer state is a pointer to the next unread byte, and the line and column of that byte:

```c
typedef struct {
    const char *cur;   /* the next byte to read */
    int         line;
    int         col;
} lexer;
```

Everything the lexer does is built on one primitive, **advance**: consume a byte, and keep the
line and column in step with it. A newline starts a new line and resets the column; any other
byte moves one column right.

```c
static char advance(lexer *lx) {
    char c = *lx->cur++;
    if (c == '\n') { lx->line++; lx->col = 1; }
    else lx->col++;
    return c;
}
```

Because every byte goes through `advance`, the position is always right and the rest of the
lexer never does arithmetic on it. Columns count bytes, not characters: a UTF-8 character
that takes two bytes counts as two columns. That is the usual compromise, and it is what
compilers like GCC report too.

## One token at a time

`lex_next` skips whitespace, records where the token starts, then decides by looking at the
first byte. The shape is a series of cases:

```c
token lex_next(lexer *lx) {
    skip_space(lx);
    token t = { .kind = TOK_EOF, .start = lx->cur, .len = 0,
                .line = lx->line, .col = lx->col };
    char c = *lx->cur;
    if (c == '\0') return t;          /* the end of the string */

    if (is_digit(c)) { /* scan a number */ }
    if (is_alpha(c)) { /* scan an identifier */ }
    /* otherwise a single-byte token */
}
```

The `line` and `col` are copied *before* scanning, so they describe the first byte of the
token, not where the lexer ended up. A C string ends with the byte `'\0'`, so reading
`*lx->cur` is safe until you consume that byte, and the lexer never advances past it: the EOF
case returns without calling `advance`. That is the one invariant that keeps every later read
inside the string.

A number is digits, then optionally a dot and more digits. The lookahead `lx->cur[1]` is what
stops `7.` from being read as a number with a dangling dot: the dot is only part of the number
if a digit follows it.

```c
if (is_digit(c)) {
    while (is_digit(*lx->cur)) advance(lx);
    if (*lx->cur == '.' && is_digit(lx->cur[1])) {
        advance(lx);
        while (is_digit(*lx->cur)) advance(lx);
    }
    t.kind = TOK_NUMBER;
    t.len = (size_t)(lx->cur - t.start);
    char buf[64];
    if (t.len >= sizeof buf) { t.kind = TOK_ERROR; return t; }
    memcpy(buf, t.start, t.len);
    buf[t.len] = '\0';
    t.number = strtod(buf, nullptr);
    return t;
}
```

Why copy the digits into `buf` before calling `strtod`? Because `strtod` reads until *its* idea
of the number ends, and it accepts more than this lexer's grammar: `0x1F`, `inf`, `1e5`. The
token's bytes are already known to be plain digits and a dot, so a NUL-terminated copy makes
`strtod` see exactly those and nothing past them.

Identifiers are a letter or underscore followed by letters, digits and underscores. Anything
else is one byte, and a `switch` maps it to a kind. A byte the language does not know becomes a
`TOK_ERROR` token rather than stopping the lexer:

```c
advance(lx);
t.len = 1;
switch (c) {
case '+': t.kind = TOK_PLUS;   break;
case '-': t.kind = TOK_MINUS;  break;
/* ... */
default:  t.kind = TOK_ERROR;  break;
}
return t;
```

The classifiers are written out by hand, `c >= '0' && c <= '9'`, not taken from `<ctype.h>`.
`isdigit` takes an `int` that must be `EOF` or the value of an `unsigned char`, and a plain
`char` holding a byte above 127 can be negative: passing it is undefined behaviour. The two-line
comparison has no such trap.

## Running it

A tiny `main` prints the stream, one token per line as `line:col KIND "text"`:

```console
$ gcc -std=c23 -Wall -Wextra lexer.c main.c -o prog
$ ./prog "rate * (1 + 0.05) ^ 2"
1:1 IDENT "rate"
1:6 STAR "*"
1:8 LPAREN "("
1:9 NUMBER "1"
1:11 PLUS "+"
1:13 NUMBER "0.05"
1:17 RPAREN ")"
1:19 CARET "^"
1:21 NUMBER "2"
1:22 EOF
```

Each position matches the diagram above. Now a source with two lines and a character the
language does not have:

```console
$ ./prog "x1 + 3
 @ 4;"
1:1 IDENT "x1"
1:4 PLUS "+"
1:6 NUMBER "3"
2:2 ERROR "@"
2:4 NUMBER "4"
2:5 SEMI ";"
2:6 EOF
```

The `@` is reported at `2:2` (the second line, the second column, after one leading space), and
the lexer carried on, so `4` and `;` still come out. A lexer that stops at the first bad byte
forces you to fix errors one at a time; one that emits an error token lets the parser decide
what to do, which is how a later lesson reports several errors from one run. And a number that
ends in a dot:

```console
$ ./prog "7."
1:1 NUMBER "7"
1:2 ERROR "."
1:3 EOF
```

The lookahead did its job: `7` is a number, the lone `.` is an error.

```quiz
id: token-is-view
question: "What does a `token`'s `start` field hold, and why does that matter?"
options:
  - text: A pointer into the original source buffer, so the source must stay alive as long as its tokens are used.
    correct: true
    why: The token is a view (pointer plus length), not a copy, so freeing or overwriting the source leaves it dangling.
  - text: A pointer to a fresh NUL-terminated copy the lexer allocated.
    why: The lexer allocates nothing; copying every token would need a malloc and a free each.
  - text: The byte offset of the token from the start of the file.
    why: It is a pointer, not an offset; line and col carry the position.
  - text: The first character of the token, as a `char`.
    why: It is a `const char *`, an address, so the whole text can be read through it with the length.
explain: "A token is a view: `start` and `len` name a slice of the source. That is why lexing needs no allocation, and why the source has to outlive the tokens."
```

```quiz
id: lexer-trace
question: "The lexer runs on the 5-byte string `a\n  1` (the letter a, a newline, two spaces, the digit 1). What are the `line:col` of the `NUMBER` token?"
options:
  - text: 2:3
    correct: true
    why: The newline moved to line 2, column 1; two spaces moved to column 3; the digit starts there.
  - text: 1:5
    why: The newline starts a new line, so the line is 2 and the column restarts at 1.
  - text: 2:4
    why: Two spaces after the line start put the next byte at column 3; columns are 1-based.
  - text: 2:2
    why: There are two spaces before the digit, so it is at column 3, not 2.
explain: "`advance` resets the column to 1 on a newline and adds one per byte after that. The first column is 1, so after two spaces the digit is at column 3 of line 2."
```

## Write the lexer

```task
id: write-lexer
title: Write lex_next
goal: |
  In `~/lab/parsing/lexer`, `lexer.c` has `lex_init`, `tok_name`, `advance` and `skip_space`
  written, and `lex_next` skips whitespace and returns EOF for everything. Finish it:

  - a number is digits, optionally `.` followed by at least one digit; set `token.number`
    with `strtod` on a NUL-terminated copy of the digits;
  - an identifier is a letter or `_` followed by letters, digits and `_`;
  - `+ - * / ^ ( ) ;` are one-byte tokens of the matching kind;
  - any other byte is a one-byte `TOK_ERROR`, and lexing continues after it.

  Every token records the `line` and `col` of its first byte, and its `start` and `len`.
  Do not use `<ctype.h>`: compare the bytes yourself. Check it with
  `gcc -std=c23 -Wall -Wextra lexer.c main.c -o prog && ./prog "rate * (1 + 0.05)"`.
hints:
  - "Copy `line` and `col` into the token before scanning, then call `advance` for every byte you consume."
  - "A dot belongs to a number only when `lx->cur[1]` is a digit; otherwise it is an error token."
  - "`t.len = (size_t)(lx->cur - t.start);` gives the length after scanning."
folder: /home/learner/lab/parsing/lexer
setup: |
  @include shared/lex.sh
  prepare_lex
checks:
  - name: kinds, text and number values
    run: |
      cy-test /home/learner/lab/parsing/lexer <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "lexer.h"
      CY_TEST(kinds_text_values) {
          lexer lx;
          lex_init(&lx, "rate * (1 + 0.05) ^ x2;");
          tok_kind want[] = { TOK_IDENT, TOK_STAR, TOK_LPAREN, TOK_NUMBER, TOK_PLUS, TOK_NUMBER,
                              TOK_RPAREN, TOK_CARET, TOK_IDENT, TOK_SEMI, TOK_EOF };
          for (int i = 0; i < 11; i++) {
              token t = lex_next(&lx);
              CY_ASSERT_EQ(t.kind, want[i]);
          }
          lex_init(&lx, "rate 0.05 x2");
          token t = lex_next(&lx);
          CY_ASSERT_EQ(t.len, 4);
          CY_ASSERT(memcmp(t.start, "rate", 4) == 0);
          t = lex_next(&lx);
          CY_ASSERT(t.number == 0.05);
          CY_ASSERT_EQ(t.len, 4);
          t = lex_next(&lx);
          CY_ASSERT_EQ(t.len, 2);
          CY_ASSERT_EQ(lex_next(&lx).kind, TOK_EOF);
      }
      T
    expect: ok
  - name: lines and columns
    run: |
      cy-test /home/learner/lab/parsing/lexer <<'T'
      #include <cy/assert.h>
      #include "lexer.h"
      CY_TEST(positions) {
          lexer lx;
          lex_init(&lx, "a +\n  b\n\n   42");
          token t = lex_next(&lx);
          CY_ASSERT_EQ(t.line, 1); CY_ASSERT_EQ(t.col, 1);
          t = lex_next(&lx);
          CY_ASSERT_EQ(t.line, 1); CY_ASSERT_EQ(t.col, 3);
          t = lex_next(&lx);
          CY_ASSERT_EQ(t.line, 2); CY_ASSERT_EQ(t.col, 3);
          t = lex_next(&lx);
          CY_ASSERT_EQ(t.kind, TOK_NUMBER);
          CY_ASSERT_EQ(t.line, 4); CY_ASSERT_EQ(t.col, 4);
          t = lex_next(&lx);
          CY_ASSERT_EQ(t.kind, TOK_EOF);
          CY_ASSERT_EQ(t.line, 4); CY_ASSERT_EQ(t.col, 6);
      }
      T
    expect: ok
  - name: a stray byte is a token and lexing continues
    run: |
      cy-test /home/learner/lab/parsing/lexer <<'T'
      #include <cy/assert.h>
      #include "lexer.h"
      CY_TEST(errors) {
          lexer lx;
          lex_init(&lx, "1 @ 2 7. \xe9 3");
          CY_ASSERT_EQ(lex_next(&lx).kind, TOK_NUMBER);
          token t = lex_next(&lx);
          CY_ASSERT_EQ(t.kind, TOK_ERROR);
          CY_ASSERT_EQ(t.col, 3);
          CY_ASSERT_EQ(t.len, 1);
          CY_ASSERT(lex_next(&lx).number == 2);
          t = lex_next(&lx);
          CY_ASSERT_EQ(t.kind, TOK_NUMBER);
          CY_ASSERT_EQ(t.len, 1);
          CY_ASSERT_EQ(lex_next(&lx).kind, TOK_ERROR);
          CY_ASSERT_EQ(lex_next(&lx).kind, TOK_ERROR);
          CY_ASSERT_EQ(lex_next(&lx).kind, TOK_NUMBER);
          CY_ASSERT_EQ(lex_next(&lx).kind, TOK_EOF);
      }
      T
    expect: ok
  - name: the token dump matches
    run: cy-run /home/learner/lab/parsing/lexer "x1 + 3"
    expect: |
      1:1 IDENT "x1"
      1:4 PLUS "+"
      1:6 NUMBER "3"
      1:7 EOF
solution: |
  cd /home/learner/lab/parsing/lexer
  cat > lexer.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "lexer.h"

  void lex_init(lexer *lx, const char *src) {
      lx->cur = src;
      lx->line = 1;
      lx->col = 1;
  }

  const char *tok_name(tok_kind k) {
      switch (k) {
      case TOK_EOF:    return "EOF";
      case TOK_NUMBER: return "NUMBER";
      case TOK_IDENT:  return "IDENT";
      case TOK_PLUS:   return "PLUS";
      case TOK_MINUS:  return "MINUS";
      case TOK_STAR:   return "STAR";
      case TOK_SLASH:  return "SLASH";
      case TOK_CARET:  return "CARET";
      case TOK_LPAREN: return "LPAREN";
      case TOK_RPAREN: return "RPAREN";
      case TOK_SEMI:   return "SEMI";
      case TOK_ERROR:  return "ERROR";
      }
      return "?";
  }

  static bool is_digit(char c) { return c >= '0' && c <= '9'; }
  static bool is_alpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'; }

  /* Consume one byte and keep the line and column in step. */
  static char advance(lexer *lx) {
      char c = *lx->cur++;
      if (c == '\n') { lx->line++; lx->col = 1; }
      else lx->col++;
      return c;
  }

  static void skip_space(lexer *lx) {
      while (*lx->cur == ' ' || *lx->cur == '\t' || *lx->cur == '\n' || *lx->cur == '\r')
          advance(lx);
  }

  token lex_next(lexer *lx) {
      skip_space(lx);
      token t = { .kind = TOK_EOF, .start = lx->cur, .len = 0, .line = lx->line, .col = lx->col };
      char c = *lx->cur;
      if (c == '\0') return t;

      if (is_digit(c)) {
          while (is_digit(*lx->cur)) advance(lx);
          if (*lx->cur == '.' && is_digit(lx->cur[1])) {
              advance(lx);
              while (is_digit(*lx->cur)) advance(lx);
          }
          t.kind = TOK_NUMBER;
          t.len = (size_t)(lx->cur - t.start);
          char buf[64];
          if (t.len >= sizeof buf) { t.kind = TOK_ERROR; return t; }
          memcpy(buf, t.start, t.len);
          buf[t.len] = '\0';
          t.number = strtod(buf, nullptr);
          return t;
      }

      if (is_alpha(c)) {
          while (is_alpha(*lx->cur) || is_digit(*lx->cur)) advance(lx);
          t.kind = TOK_IDENT;
          t.len = (size_t)(lx->cur - t.start);
          return t;
      }

      advance(lx);
      t.len = 1;
      switch (c) {
      case '+': t.kind = TOK_PLUS;   break;
      case '-': t.kind = TOK_MINUS;  break;
      case '*': t.kind = TOK_STAR;   break;
      case '/': t.kind = TOK_SLASH;  break;
      case '^': t.kind = TOK_CARET;  break;
      case '(': t.kind = TOK_LPAREN; break;
      case ')': t.kind = TOK_RPAREN; break;
      case ';': t.kind = TOK_SEMI;   break;
      default:  t.kind = TOK_ERROR;  break;
      }
      return t;
  }
  C
  gcc -std=c23 -Wall -Wextra lexer.c main.c -o prog
  ./prog "rate * (1 + 0.05)"
```

````mistakes
**Keeping tokens after the source is gone.** A token's `start` points into the buffer the
lexer read. Free that buffer and every token made from it points at freed memory:

```console
$ gcc -std=c23 -g -fsanitize=address lexer.c main.c -o prog && ./prog
=================================================================
==81630==ERROR: AddressSanitizer: heap-use-after-free on address 0x7b49bd9e0010 at pc 0x55dc48332308 bp 0x7ffdd33b0740 sp 0x7ffdd33b0730
READ of size 1 at 0x7b49bd9e0010 thread T0
    #0 0x55dc48332307 in main /home/learner/cap/l1d/main.c:12
```

The program `strdup`ed its source, lexed one token, called `free(src)`, then read
`t.start[0]`. If tokens have to outlive their text, copy what you need (a later lesson copies
names into an arena) or keep the source alive for as long as you keep the tokens.

**Adding a token kind and forgetting `tok_name`.** A `switch` over an enum with no `default`
lets the compiler tell you when a case is missing. Delete the `TOK_SEMI` case from `tok_name`
and both compilers say so under `-Wall`. GCC:

```console
$ gcc -std=c23 -Wall -Wextra -c lexer.c -o /dev/null
lexer.c: In function 'tok_name':
lexer.c:12:5: warning: enumeration value 'TOK_SEMI' not handled in switch [-Wswitch]
   12 |     switch (k) {
      |     ^~~~~~~
```

and Clang, which names the same flag and points at the expression being switched on:

```console
$ clang -std=c23 -Wall -Wextra -c lexer.c -o /dev/null
lexer.c:12:13: warning: enumeration value 'TOK_SEMI' not handled in switch [-Wswitch]
   12 |     switch (k) {
      |             ^
1 warning generated.
```

That warning only works if the `switch` has no `default`. Adding `default:` to silence it is the
mistake: the next token kind you add will fall into the default and nobody will be told.
````
