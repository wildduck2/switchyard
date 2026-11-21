---
id: lexer
title: "A lexer with quoting"
summary: "Turn a command line into a stream of tokens: words with their quotes and escapes resolved, and the operators that separate them. This is the first stage the parser reads from."
minutes: 18
objectives:
  - Tokenize a line into words and the operators pipe, and-or, redirection and ampersand
  - Resolve single quotes, double quotes and backslash escapes into the final word text
  - Record whether a word was quoted, so later stages know not to expand it
sources:
  - title: "Shell Command Language: quoting (POSIX)"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/utilities/V3_chap02.html
  - title: "cppreference: character constants and escapes"
    url: https://en.cppreference.com/w/c/language/escape
resources:
  - title: "Crafting Interpreters: Scanning"
    url: https://craftinginterpreters.com/scanning.html
    kind: article
    note: The clearest short treatment of writing a hand lexer, character by character.
---

The first lesson split a line on spaces, so `echo hello` worked but `echo 'hello world'` passed
`echo` the two arguments `'hello` and `world'`, quote characters and all. A real shell does not
see spaces as the only thing that matters. It sees *tokens*, words and the operators between
them. `ls -l | grep '.c'` is five tokens, `ls`, `-l`, `|`, `grep` and `.c`, because the quotes
are removed from the word they group and the `|` is an operator even with no spaces around it.
This lesson writes the *lexer*, also called a scanner or tokenizer, the stage that turns a flat
line of characters into that token stream.

## What a token is

A token is one meaningful unit of the line. In this shell there are two kinds that matter,
*words*, the command name and its arguments with quotes already removed, and *operators*, `|`,
`&&`, `||`, `;`, `&`, `<`, `>`, `>>` and `<<`. The lexer walks the line left to right, skips
spaces, and emits one token at a time, ending with an end-of-input marker `T_EOF` so the parser
always has a sentinel to stop at.

```text
   ls   -l   |   grep   'a b'
   |    |    |   |       |
  WORD WORD PIPE WORD   WORD("a b")      then T_EOF
```

The subtle part is quoting. There are three rules, and the lexer has to apply them while it
builds each word:

- *Single quotes* `'...'` are literal. Every character inside is kept as-is, so `'a | b'` is
  one word containing a pipe character.
- *Double quotes* `"..."` also group, but a backslash still escapes `"`, `\`, `$` and a backtick
  inside them. Variable expansion happens inside double quotes, which is why the lexer records
  that the word was double-quoted instead of expanding now.
- A *backslash* `\` outside quotes escapes the next character, so `a\ b` is the single word
  `a b`.

The lexer's job is to produce the final word text with quotes removed, plus two flags, whether
the word held a single-quoted part, which blocks `$` and `*` expansion later, and whether it
held a double-quoted part, which blocks `*` globbing. Keeping those flags is how a later stage
knows that `'$HOME'` must stay literal while `"$HOME"` expands.

## Building a word

Each word is built one character at a time into a small growable buffer. When the scanner meets
a quote it switches into a sub-loop that copies the quoted run, and when it meets a space or an
operator character the word ends. In the finished `lexer.c` the quote handling reads:

```c
if (*s == '\'') {                 /* single quotes: everything literal */
    had_s = 1; s++;
    while (*s && *s != '\'') buf_putc(&w, *s++);
    if (*s == '\'') s++;
} else if (*s == '"') {           /* double quotes: backslash still escapes " \ $ ` */
    had_d = 1; s++;
    while (*s && *s != '"') {
        if (*s == '\\' && (s[1]=='"' || s[1]=='\\' || s[1]=='$' || s[1]=='`')) { s++; buf_putc(&w, *s++); }
        else buf_putc(&w, *s++);
    }
    if (*s == '"') s++;
}
```

Operators are recognized before words, and the two-character ones (`&&`, `||`, `>>`, `<<`) are
checked before the one-character ones so `>>` is never read as two `>` tokens.

## Running it

A test links the library and calls `lex` directly, then reads the tokens it produced. With the
task below finished, this one checks that the lexer resolves a single-quoted word, a
double-quoted word and a backslash escape. `cy-test` builds the test from its standard input,
here a heredoc that ends at the line `T`, and prints `ok` when every assertion holds:

```console
$ cy-test ~/lab/project-shell/shell <<'T'
#include <cy/assert.h>
#include "shell.h"
CY_TEST(quoting) {
    tok_list t = lex("echo 'a b' \"c d\" e\\ f");
    CY_ASSERT_STR(t.items[1].text, "a b");
    CY_ASSERT(t.items[1].had_squote == 1);
    CY_ASSERT_STR(t.items[2].text, "c d");
    CY_ASSERT_STR(t.items[3].text, "e f");
    tok_free(&t);
}
T
ok
```

Each quoted run collapsed into one word with its quotes gone, and `e\ f` became the single word
`e f`. The naive splitter from the first lesson would have made seven words of that line, `echo`,
`'a`, `b'`, `"c`, `d"`, `e\` and `f`, with the quote characters left in. The lexer makes four,
clean.

```quiz
id: single-vs-double
question: "The lexer reads the word `'$HOME'` (in single quotes). What word text does it produce, and what does it record?"
options:
  - text: "The literal text `$HOME`, flagged as single-quoted so later expansion leaves it alone."
    correct: true
    why: Single quotes are literal. The lexer removes the quotes but records that the word was single-quoted so `$HOME` is not expanded.
  - text: "The value of the HOME variable, expanded immediately."
    why: The lexer does not expand variables, and single quotes forbid expansion entirely, which is why it records the flag.
  - text: "The text `'$HOME'` with the quotes kept."
    why: The lexer removes the quotes from the word text and keeps a flag in their place.
  - text: "An error, because `$` is not allowed in single quotes."
    why: "`$` is an ordinary character inside single quotes, kept literally."
explain: "Single quotes are literal. The lexer strips the quotes to get `$HOME` and sets the single-quote flag, so the later expansion step knows to leave it untouched."
```

```quiz
id: greedy-operators
question: "Why does the lexer check for `>>` before it checks for `>`?"
options:
  - text: "So the append operator `>>` is read as one token instead of two separate `>` tokens."
    correct: true
    why: Checking the two-character operator first makes the lexer greedy, so `>>` is one T_DGREAT rather than two T_GREAT.
  - text: "Because `>` is not a valid operator on its own."
    why: "`>` is a valid redirection operator. Both exist, and the order of the checks decides which is matched for `>>`."
  - text: "Because `>>` must appear before `>` in the input line."
    why: The order of checks in the lexer has nothing to do with order in the input. It decides how a two-character run is tokenized.
  - text: "To make `>>` and `>` hash to different token kinds."
    why: There is no hashing, and the reason is greedy matching of the longer operator first.
explain: "A lexer matches the longest operator it can. Checking `>>` first means a run of two `>` becomes one append token, not two truncation tokens."
```

## Write the lexer

```task
id: write-lexer
title: Tokenize with quotes and operators
goal: |
  In `~/lab/project-shell/shell`, `lexer.c` still holds the first lesson's naive splitter. It
  breaks the line on spaces only, keeps quote characters in the word, and never emits an
  operator token.

  Rewrite `lexer.c` so `lex` produces real tokens. Recognize the operators `|`, `&&`, `||`,
  `;`, `&`, `<`, `>`, `>>` and `<<`, longer ones first, and build each word with single quotes,
  double quotes and backslash escapes resolved, setting `had_squote` and `had_dquote`. End the
  list with a `T_EOF` token.
hints:
  - "Skip spaces, then check two-character operators (`&&`, `||`, `>>`, `<<`) before one-character ones, then fall through to building a word."
  - "A word ends at a space or any operator character, and inside it you handle `'`, `\"` and `\\` specially."
  - "Set `had_squote` when a single-quoted run appears and `had_dquote` for a double-quoted run. The word text itself never keeps the quote characters."
folder: /home/learner/lab/project-shell/shell
setup: |
  @include shared/lexer.sh
  prepare_lexer
checks:
  - name: words, quotes and operators tokenize correctly
    run: |
      cy-test /home/learner/lab/project-shell/shell <<'T'
      #include <cy/assert.h>
      #include "shell.h"
      CY_TEST(quoting_and_ops) {
          tok_list t = lex("ls -l | grep 'a b' > out");
          CY_ASSERT_STR(t.items[0].text, "ls");
          CY_ASSERT_EQ(t.items[2].kind, T_PIPE);
          CY_ASSERT_STR(t.items[4].text, "a b");
          CY_ASSERT(t.items[4].had_squote == 1);
          CY_ASSERT_EQ(t.items[5].kind, T_GREAT);
          CY_ASSERT_STR(t.items[6].text, "out");
          CY_ASSERT_EQ(t.items[7].kind, T_EOF);
          tok_free(&t);
      }
      CY_TEST(append_is_one_token) {
          tok_list t = lex("echo hi >> log");
          CY_ASSERT_EQ(t.items[2].kind, T_DGREAT);
          tok_free(&t);
      }
      T
    expect: ok
  - name: a quoted word keeps its spaces when the shell runs it
    run: |
      printf "echo 'a    b'\n" | cy-run /home/learner/lab/project-shell/shell
    expect: "a    b"
solution: |
  cd /home/learner/lab/project-shell/shell
  cat > lexer.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "shell.h"

  typedef struct { char *p; size_t len, cap; } buf;

  static void buf_putc(buf *b, char c) {
      if (b->len + 1 >= b->cap) {
          size_t cap = b->cap ? b->cap * 2 : 16;
          b->p = realloc(b->p, cap);
          b->cap = cap;
      }
      b->p[b->len++] = c;
  }

  static void push(tok_list *t, token tok) {
      if (t->len == t->cap) {
          size_t cap = t->cap ? t->cap * 2 : 8;
          t->items = realloc(t->items, cap * sizeof *t->items);
          t->cap = cap;
      }
      t->items[t->len++] = tok;
  }

  static void push_op(tok_list *t, tok_kind k) {
      push(t, (token){ .kind = k, .text = nullptr, .had_squote = 0, .had_dquote = 0 });
  }

  tok_list lex(const char *line) {
      tok_list t = { 0 };
      const char *s = line;
      while (*s) {
          if (*s == ' ' || *s == '\t') { s++; continue; }
          if (*s == '|') { if (s[1] == '|') { push_op(&t, T_OR); s += 2; } else { push_op(&t, T_PIPE); s++; } continue; }
          if (*s == '&') { if (s[1] == '&') { push_op(&t, T_AND); s += 2; } else { push_op(&t, T_AMP); s++; } continue; }
          if (*s == ';') { push_op(&t, T_SEMI); s++; continue; }
          if (*s == '<') { if (s[1] == '<') { push_op(&t, T_DLESS); s += 2; } else { push_op(&t, T_LESS); s++; } continue; }
          if (*s == '>') { if (s[1] == '>') { push_op(&t, T_DGREAT); s += 2; } else { push_op(&t, T_GREAT); s++; } continue; }
          buf w = { 0 };
          int had_s = 0, had_d = 0;
          while (*s && *s != ' ' && *s != '\t' && *s != '|' && *s != '&' &&
                 *s != ';' && *s != '<' && *s != '>') {
              if (*s == '\'') {
                  had_s = 1; s++;
                  while (*s && *s != '\'') buf_putc(&w, *s++);
                  if (*s == '\'') s++;
              } else if (*s == '"') {
                  had_d = 1; s++;
                  while (*s && *s != '"') {
                      if (*s == '\\' && (s[1] == '"' || s[1] == '\\' || s[1] == '$' || s[1] == '`')) {
                          s++; buf_putc(&w, *s++);
                      } else {
                          buf_putc(&w, *s++);
                      }
                  }
                  if (*s == '"') s++;
              } else if (*s == '\\') {
                  s++;
                  if (*s) buf_putc(&w, *s++);
              } else {
                  buf_putc(&w, *s++);
              }
          }
          buf_putc(&w, '\0');
          push(&t, (token){ .kind = T_WORD, .text = w.p, .had_squote = had_s, .had_dquote = had_d });
      }
      push_op(&t, T_EOF);
      return t;
  }

  void tok_free(tok_list *t) {
      for (size_t i = 0; i < t->len; i++) free(t->items[i].text);
      free(t->items);
      t->items = nullptr;
      t->len = t->cap = 0;
  }
  C
  cy-build .
```

````mistakes
A word is built into a buffer, and the buffer has to leave room for the terminating `'\0'`. Code
that sizes the buffer to the number of characters and forgets the extra byte writes the `'\0'`
one past the end. `word.c` makes that mistake in a function that copies a word out of a line:

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *copy_word(const char *s, size_t n) {
    char *w = malloc(n);            /* wrong: no room for the '\0' */
    memcpy(w, s, n);
    w[n] = '\0';                    /* one past the end */
    return w;
}

int main(void) {
    char *w = copy_word("hello world", 5);
    printf("%s\n", w);
    free(w);
    return 0;
}
```

Under AddressSanitizer the write is caught as it happens:

```console
$ gcc -std=c23 -g -fsanitize=address word.c -o word && ./word
=================================================================
==69035==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1f981e0015 at pc 0xaaaae3e70bf4 bp 0xfffff9305b20 sp 0xfffff9305b10
WRITE of size 1 at 0xfc1f981e0015 thread T0
    #0 0xaaaae3e70bf0 in copy_word /home/learner/wd/word.c:8
    #1 0xaaaae3e70c18 in main /home/learner/wd/word.c:13
…
0xfc1f981e0015 is located 0 bytes after 5-byte region [0xfc1f981e0010,0xfc1f981e0015)
allocated by thread T0 here:
    #0 0xffff99247354 in malloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:67
    #1 0xaaaae3e70b7c in copy_word /home/learner/wd/word.c:6
    #2 0xaaaae3e70c18 in main /home/learner/wd/word.c:13
…
SUMMARY: AddressSanitizer: heap-buffer-overflow /home/learner/wd/word.c:8 in copy_word
…
```

The cut lines are the C library's startup frames and the shadow-memory map ASan prints after
the summary. Line 8 is `w[n] = '\0'`, a one-byte write 0 bytes after the 5-byte region
`malloc` returned on line 6. Without ASan the program would most likely print `hello` and carry
on, with the stray byte landing in the allocator's own bookkeeping. In the shell's lexer the
`buf_putc` helper grows the buffer with room to spare, and the loop writes an explicit
`buf_putc(&w, '\0')` at the end, so the word is always a proper C string. The lesson's grader
runs under this same sanitizer, so an off-by-one here is a failed test, not a mystery crash three
lessons later.
````
