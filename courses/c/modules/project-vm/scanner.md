---
id: scanner
title: "The scanner"
summary: "Turn a program's text into tokens that point back into the source, with line numbers, keywords, numbers, strings and error tokens."
minutes: 24
objectives:
  - "Scan source into tokens that borrow their text from the source buffer"
  - "Match one- and two-character operators, numbers, strings and keywords"
  - "Report a bad character or an unterminated string as an error token and keep going"
sources:
  - title: "Crafting Interpreters: Scanning on Demand"
    url: https://craftinginterpreters.com/scanning-on-demand.html
  - title: "cppreference: Designated initializer and compound literals"
    url: https://en.cppreference.com/w/c/language/compound_literal
resources:
  - title: "Crafting Interpreters: Scanning"
    url: https://craftinginterpreters.com/scanning.html
    kind: book
    note: "The same job in Java, with a different structure; useful for comparison."
---

Last lesson read a program into one NUL-terminated buffer. The scanner is the first thing that
looks at it. In the parsing module you turned a string into a list of tokens before parsing
began. This scanner is lazier and cheaper: the compiler will ask for **one token at a time**,
and each token will be a small struct that **points into the source buffer** instead of
copying the text. The whole program is never turned into a list at all.

## A token is a view, not a copy

A token has a type, a pointer to where its text starts, a length, and a line number:

```c
typedef struct {
  TokenType type;
  const char *start; /* points into the source; not NUL-terminated */
  int length;
  int line;
} Token;
```

There is no `char *text` the token owns, because there is nothing to free. `start` and `length`
describe a **slice** of the source: `print` is `start` plus five bytes. C strings end at a NUL,
and a slice does not, so a token's text is printed with `%.*s`, which takes the length as an
argument (`printf("'%.*s'", t.length, t.start)`). The price is a **lifetime rule** the compiler
must obey: the source buffer must stay alive for as long as any token from it is in use. That
is easy here, because `main` frees the source only after everything is done.

The scanner's state is three fields: where the current token began, the character about to be
read, and the line:

```c
typedef struct {
  const char *start;
  const char *current;
  int line;
} Scanner;
```

Token types come from an **X-macro**, a list written once and expanded twice: `TOKEN_LIST(X)`
produces the enum names, and again produces the name strings that `--tokens` prints. Adding a
token later is one edit in one place. You will meet the same trick in the opcode list.

## One token at a time

`scanner_next` has the same four steps every time: skip whitespace and comments, mark where the
token starts, read one character, decide what it begins.

```c
Token scanner_next(Scanner *s) {
  skip_space(s);
  s->start = s->current;
  if (at_end(s)) return make(s, TOK_EOF);
  char c = advance(s);
  if (is_alpha(c)) return identifier(s);
  if (is_digit(c)) return number(s);
  switch (c) {
  case '(': return make(s, TOK_LEFT_PAREN);
  case '-': return make(s, TOK_MINUS);
  case '!': return make(s, match(s, '=') ? TOK_BANG_EQUAL : TOK_BANG);
  case '<': return make(s, match(s, '=') ? TOK_LESS_EQUAL : TOK_LESS);
  case '"': return string(s);
  /* ... the other punctuation ... */
  }
  return error_token(s, "Unexpected character.");
}
```

`match` is the two-character trick: after reading `!`, look at the next character, and only if
it is `=` consume it too. `make` builds the token from `start` and `current`, a compound
literal that is returned by value, so there is no allocation. `at_end` is `*s->current == '\0'`:
that is why the last lesson insisted on the terminator.

Whitespace skipping also keeps the line count. A newline increments `s->line`; a `//` comment
runs to the end of the line but does not eat the newline, so the same loop counts it:

```c
static void skip_space(Scanner *s) {
  for (;;) {
    switch (peek(s)) {
    case ' ': case '\r': case '\t': advance(s); break;
    case '\n': s->line++; advance(s); break;
    case '/':
      if (peek_next(s) != '/') return;
      while (peek(s) != '\n' && !at_end(s)) advance(s);
      break;
    default: return;
    }
  }
}
```

A lone `/` is the division operator, so `peek_next` looks one character ahead before the scanner
commits to a comment. It is the only place the scanner needs two characters of lookahead.

## Numbers, strings and keywords

A number is digits, then optionally a `.` followed by **at least one** digit; the scanner looks
past the dot with `peek_next` so that `7.` is the number `7` and then a stray dot. A string runs
to the next `"`, and a newline inside it still counts as a line. If the source ends first, the
result is not a crash but a token:

```c
static Token string(Scanner *s) {
  while (peek(s) != '"' && !at_end(s)) {
    if (peek(s) == '\n') s->line++;
    advance(s);
  }
  if (at_end(s)) return error_token(s, "Unterminated string.");
  advance(s); /* the closing quote */
  return make(s, TOK_STRING);
}
```

An **error token** has type `TOK_ERROR` and its `start` points at a string literal in the
program's read-only data, not into the source. Its `length` is that message's length. The
compiler will print it as an error and carry on, so one typo does not stop the whole scan.

A word that starts with a letter is either a keyword or an identifier. With twelve keywords a
table is plenty: scan the whole word first, then compare it against each keyword's length and
bytes with `memcmp`. Scan first and compare after, or `variable` would be read as `var`
followed by `iable`.

```console
$ printf 'var total = 3.5; // sum\nprint total >= 2 and "hi";\n' | ./prog --tokens
   1 VAR            'var'
   1 IDENTIFIER     'total'
   1 EQUAL          '='
   1 NUMBER         '3.5'
   1 SEMICOLON      ';'
   2 PRINT          'print'
   2 IDENTIFIER     'total'
   2 GREATER_EQUAL  '>='
   2 NUMBER         '2'
   2 AND            'and'
   2 STRING         '"hi"'
   2 SEMICOLON      ';'
   3 EOF            ''
```

The comment vanished, `>=` is one token, `and` is a keyword, and the string token still includes
its quotes (the compiler trims them). The final `EOF` is on line 3 because the file ends with a
newline. Errors do not stop the scan:

```console
$ printf 'print @;\n"open' | ./prog --tokens
   1 PRINT          'print'
   1 ERROR          'Unexpected character.'
   1 SEMICOLON      ';'
   2 ERROR          'Unterminated string.'
   2 EOF            ''
```

```quiz
id: scan-trace
question: "What token types does the scanner return for `a<=b!=c`, in order, before EOF?"
options:
  - text: "IDENTIFIER, LESS_EQUAL, IDENTIFIER, BANG_EQUAL, IDENTIFIER"
    correct: true
    why: "`match` takes the `=` after `<` and after `!`, so each pair is one operator."
  - text: "IDENTIFIER, LESS, EQUAL, IDENTIFIER, BANG, EQUAL, IDENTIFIER"
    why: "That is what happens if the scanner never looks at the character after `<` or `!`."
  - text: "IDENTIFIER, LESS_EQUAL, IDENTIFIER, BANG, EQUAL, IDENTIFIER"
    why: "Both operators are handled the same way with `match`: `!=` is one token too."
  - text: "IDENTIFIER, LESS, EQUAL_EQUAL, IDENTIFIER, BANG_EQUAL, IDENTIFIER"
    why: "There is no second `=` after `<`, so no EQUAL_EQUAL appears."
explain: "Each of `<` and `!` asks `match(s, '=')`. When it succeeds the two characters become one token, so the stream is IDENTIFIER LESS_EQUAL IDENTIFIER BANG_EQUAL IDENTIFIER."
```

```quiz
id: scan-lifetime
question: "A token's `start` points into the source buffer. What must the compiler never do?"
options:
  - text: "Free the source buffer while it still holds a token it will read"
    correct: true
    why: "The token owns no text. If the buffer is freed, `start` dangles."
  - text: "Compare two tokens' lengths"
    why: "Lengths are plain integers in the struct and always safe to read."
  - text: "Copy a token struct into another variable"
    why: "Copying the struct copies the pointer and the length, not the text, so it is cheap and safe while the source lives."
  - text: "Print a token with `%.*s`"
    why: "That is exactly how a non-NUL-terminated slice is printed."
explain: "A token is a view into the source. Nothing is copied, so nothing is owned: the source must outlive every token taken from it."
```

```task
id: write-the-scanner
title: Write the scanner
goal: |
  In `~/lab/project-vm/vm`, `scanner.h` declares the token types and the two functions, and
  `main.c` already has a `--tokens` flag. `scanner.c` is a stub that returns end of file forever.
  Write `scanner_next` and what it needs:

  - skip spaces, tabs, carriage returns, newlines (counting lines) and `//` comments;
  - one- and two-character operators: `!` `!=` `=` `==` `<` `<=` `>` `>=`, plus `( ) { } , - + ; / *`;
  - numbers with an optional fractional part, and strings between double quotes (a newline inside
    one counts as a line);
  - identifiers (letters, digits and `_`, not starting with a digit) and the twelve keywords
    `and else false fun if nil or print return true var while`;
  - `TOK_ERROR` tokens whose text is `Unexpected character.` or `Unterminated string.`

  Tokens must point into the source, not copy it.
hints:
  - "Scan the whole identifier first, then compare its length and bytes against a keyword table."
  - "`match(s, '=')` consumes the next character only when it is `=`; use it for `!`, `=`, `<` and `>`."
  - "After the loop in `string`, check `at_end` before consuming the closing quote."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/scanner.sh
  prepare_scanner
checks:
  - name: Operators, including the two-character ones
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "scanner.h"
      CY_TEST(operators) {
        Scanner s;
        scanner_init(&s, "!= == <= >= ! = < > ( ) { } , - + ; / *");
        TokenType want[] = {TOK_BANG_EQUAL, TOK_EQUAL_EQUAL, TOK_LESS_EQUAL, TOK_GREATER_EQUAL,
          TOK_BANG, TOK_EQUAL, TOK_LESS, TOK_GREATER, TOK_LEFT_PAREN, TOK_RIGHT_PAREN,
          TOK_LEFT_BRACE, TOK_RIGHT_BRACE, TOK_COMMA, TOK_MINUS, TOK_PLUS, TOK_SEMICOLON,
          TOK_SLASH, TOK_STAR, TOK_EOF};
        for (int i = 0; i < 19; i++) CY_ASSERT_EQ(scanner_next(&s).type, want[i]);
      }
      C
    expect: ok
  - name: Keywords, identifiers and numbers
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "scanner.h"
      CY_TEST(words) {
        Scanner s;
        scanner_init(&s, "var variable fun funny nil _x1 12 3.5 7.");
        TokenType want[] = {TOK_VAR, TOK_IDENTIFIER, TOK_FUN, TOK_IDENTIFIER, TOK_NIL,
          TOK_IDENTIFIER, TOK_NUMBER, TOK_NUMBER, TOK_NUMBER, TOK_ERROR, TOK_EOF};
        int len[] = {3, 8, 3, 5, 3, 3, 2, 3, 1, 21, 0};
        for (int i = 0; i < 11; i++) {
          Token t = scanner_next(&s);
          CY_ASSERT_EQ(t.type, want[i]);
          CY_ASSERT_EQ(t.length, len[i]);
        }
      }
      C
    expect: ok
  - name: Strings, comments, line numbers and errors
    run: |
      cy-test /home/learner/lab/project-vm/vm <<'C'
      #include <cy/assert.h>
      #include "scanner.h"
      CY_TEST(lines) {
        Scanner s;
        scanner_init(&s, "// note\nprint \"a\nb\" x @");
        Token t = scanner_next(&s);
        CY_ASSERT_EQ(t.type, TOK_PRINT);
        CY_ASSERT_EQ(t.line, 2);
        t = scanner_next(&s);
        CY_ASSERT_EQ(t.type, TOK_STRING);
        CY_ASSERT_EQ(t.length, 5);
        CY_ASSERT_EQ(t.line, 3);
        t = scanner_next(&s);
        CY_ASSERT_EQ(t.type, TOK_IDENTIFIER);
        CY_ASSERT_EQ(t.line, 3);
        t = scanner_next(&s);
        CY_ASSERT_EQ(t.type, TOK_ERROR);
        CY_ASSERT_STR(t.start, "Unexpected character.");
        scanner_init(&s, "\"open");
        t = scanner_next(&s);
        CY_ASSERT_EQ(t.type, TOK_ERROR);
        CY_ASSERT_STR(t.start, "Unterminated string.");
        CY_ASSERT_EQ(scanner_next(&s).type, TOK_EOF);
      }
      C
    expect: ok
  - name: The --tokens flag prints a program's tokens
    run: printf 'var total = 3.5; // sum\nprint total >= 2 and "hi";\n' | cy-run /home/learner/lab/project-vm/vm --tokens | sed -n '4p;10,13p'
    expect: |
      1 NUMBER         '3.5'
         2 AND            'and'
         2 STRING         '"hi"'
         2 SEMICOLON      ';'
         3 EOF            ''
solution: |
  @include shared/scanner-solve.sh
  solve_scanner
  cd /home/learner/lab/project-vm/vm && printf 'var x = 1;\n' | cy-run . --tokens
```

````mistakes
The loop in `string` has two ways to stop, and forgetting the second one turns a typo into a
memory error. Without `!at_end(s)`, an unterminated string keeps reading past the NUL
terminator, through whatever bytes follow it in the heap, until it leaves the allocation:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined *.c -o bad
$ printf '"open' | ./bad --tokens
==111109==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x7c10359e0140 at pc 0x56268fad83b5 bp 0x7ffdcc638760 sp 0x7ffdcc638750
READ of size 1 at 0x7c10359e0140 thread T0
    #0 0x56268fad83b4 in peek /home/learner/cap/m2/scanner.c:15
    #1 0x56268fad8e59 in string /home/learner/cap/m2/scanner.c:47
    #2 0x56268fad99a4 in scanner_next /home/learner/cap/m2/scanner.c:102
```

The first frame is the read, the next shows which scanner function was looping. Every loop that
walks a buffer by pointer needs an end-of-input test, because the data decides when the loop
stops, and a program that ends in the middle of a string is exactly the input that tests it.
````
