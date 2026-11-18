---
id: error-recovery
title: "Error recovery"
summary: "Report a syntax error with its line, column and what was expected, then skip to a safe place and keep parsing, so one run reports every mistake and none of them twice."
minutes: 20
objectives:
  - Report a syntax error with a position, what was expected and what was found
  - Propagate failure up the parser with a null return so each mistake is reported once
  - Recover in panic mode by skipping to the end of the statement, and guarantee the parser always makes progress
sources:
  - title: "Crafting Interpreters: Parsing Expressions (error handling)"
    url: https://craftinginterpreters.com/parsing-expressions.html
  - title: "Crafting Interpreters: Statements and State (synchronizing)"
    url: https://craftinginterpreters.com/statements-and-state.html
  - title: "snprintf(3)"
    url: https://man7.org/linux/man-pages/man3/snprintf.3p.html
resources:
  - title: "GCC: Diagnostic message formatting options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Diagnostic-Message-Formatting-Options.html
    kind: docs
    note: "How a production compiler formats the line, column and caret you are imitating."
---

The parser so far gives up at the first mistake with a one-line message that says nothing about
where. That is fine for a calculator and unusable for anything a person writes at length. Run
GCC on a file with five mistakes and it tells you about all five, each with a file, a line and a
column; a parser that stops at the first one makes you fix, recompile, and discover the next.
Producing that behaviour takes two things: an error that carries a position and a reason, and a
way to **recover**, to put the parser back into a state where it can read on and find the next
real mistake rather than inventing false ones.

## What an error says

A useful message has three parts: where, what the parser wanted, and what it found.

```text
3:8: error: expected ')' but found '6'
```

The position comes free from the lexer: every token already carries its `line` and `col`, so the
parser reports the position of the *offending token*. The parser keeps its errors in a list the
caller owns, not on standard error, so a test, an editor or a command line tool can each decide
what to do with them:

```c
#define MAX_DIAGS 16

typedef struct {
    int  line;
    int  col;
    char msg[96];
} diag;

typedef struct {
    diag items[MAX_DIAGS];
    int  count;
} diag_list;
```

The list is a fixed array with a limit. A long file can hold thousands of mistakes, and a
parser that appends without checking would overflow the array on the seventeenth, so the limit
is checked where errors are recorded and the rest are dropped, as compilers do with "too many
errors". The message is built with `snprintf`, which writes at most the buffer's size and
always adds the terminating NUL, so a long token cannot overflow it either:

```c
static void error_at(parser *p, const token *t, const char *expected) {
    if (p->diags->count == MAX_DIAGS) return;
    diag *d = &p->diags->items[p->diags->count++];
    char found[40];
    describe(t, found, sizeof found);
    d->line = t->line;
    d->col = t->col;
    snprintf(d->msg, sizeof d->msg, "expected %s but found %s", expected, found);
}
```

`describe` turns a token into words for a message: `';'`, `"end of input"`, or `the character '@'`
for a byte the lexer did not know. "Found end of input" reads better than a bare `''`.

## One mistake, one message

Every parse function returns `nullptr` after it reports an error, and every caller checks for
that and returns `nullptr` itself *without reporting again*. The failure travels up the call
stack as a value:

```c
} else if (t.kind == TOK_LPAREN) {
    next(p);
    lhs = parse_expr(p, 0);
    if (!lhs) return nullptr;              /* already reported below: pass it up */
    if (p->tok.kind != TOK_RPAREN) {
        error_at(p, &p->tok, "')'");
        return nullptr;
    }
    next(p);
}
```

Only the function that *discovers* the problem calls `error_at`. This is the other half of the
rule from the arena lesson: returning `nullptr` abandons the half-built tree, and since every
node lives in the arena, that abandonment costs nothing.

There is one subtlety, and it is where parsers go wrong. When the atom reader meets a token it
cannot use, it must *not* consume it. The parser reads `t = p->tok` and only calls `next(p)`
in the branches that accept the token; the error branch leaves the bad token as the current
one. That matters for the next step, which needs to know exactly where the parser stands.

## Panic mode: skip to a safe place

After a failure the parser is lost. It is in the middle of some rule with some token it did not
expect, and starting over from the current token would very likely produce another error that is
only a consequence of the first. Those are **cascading errors**, and they bury the real mistake.

The simplest cure is **panic mode**: skip tokens until you reach a point where a new statement
can begin, and resume there. In this language every statement ends in `;`, so the safe place is
just after the next one:

```c
/* Skip to just past the next ";" so the next statement starts clean. */
static void synchronize(parser *p) {
    while (p->tok.kind != TOK_EOF) {
        tok_kind k = p->tok.kind;
        next(p);
        if (k == TOK_SEMI) return;
    }
}
```

The statement loop is the only place that recovers:

```c
while (p.tok.kind != TOK_EOF) {
    node *s = parse_stmt(&p);
    if (s) {
        if (n < max) stmts[n++] = s;
    } else {
        synchronize(&p);
    }
}
```

Run it on a file with three mistakes, on lines 2, 3 and 4:

```console
$ cat bad.calc
1 + 2;
3 * ;
4 + (5 6);
7 @ 8;
9;
$ ./prog < bad.calc
2:5: error: expected an expression but found ';'
3:8: error: expected ')' but found '6'
4:3: error: expected ';' but found the character '@'
(+ 1 2) = 3
9 = 9
2 statements, 3 errors
```

Three mistakes, three messages, each with the right position, and the two good statements still
evaluate. Line 3 shows what skipping does: after the error at `6`, `synchronize` threw away
`6`, `)` and `;`, so line 4 started clean. Without the skip you get this instead (this is the
parser from the task below before it is finished, whose `synchronize` consumes only one token):

```console
$ ./prog < bad.calc
2:5: error: expected an expression but found ';'
3:8: error: expected ')' but found '6'
3:9: error: expected an expression but found ')'
3:10: error: expected an expression but found ';'
4:3: error: expected ';' but found the character '@'
(+ 1 2) = 3
8 = 8
9 = 9
3 statements, 5 errors
```

Two cascaded errors on line 3, and worse, a statement `8 = 8` that is not in the input as a
statement at all: the parser resumed in the middle of line 4 and took `8;` for a whole
statement. Both are symptoms of recovering at the wrong place.

## Always make progress

Panic mode has a trap that is not about messages. If `synchronize` can return without consuming
anything, and the statement parser can fail without consuming anything, the loop calls the same
function at the same token forever. The code above is safe for a reason worth stating: when
`parse_stmt` fails, the current token is not `TOK_EOF` (the loop condition), and `synchronize`
begins by consuming that token. Every pass through the loop therefore consumes at least one
token, and the tokens are finite. When you write a recovery loop, check that argument first: a
parser that hangs on bad input is worse than one that stops.

```quiz
id: cascade-cause
question: "After a syntax error in the middle of a statement, the parser reports two more errors on the same statement that are not real mistakes. What is this called, and what prevents it?"
options:
  - text: "Cascading errors; skipping tokens to a synchronization point such as the next `;` before parsing again"
    correct: true
    why: "The later errors are consequences of the parser being lost mid-rule; resuming at a statement boundary removes them."
  - text: "Stack unwinding; calling `longjmp` to the top of the program"
    why: "Unwinding is a way to leave the rule, but the parser still has to skip to a clean position."
  - text: "Backtracking; restarting the rule from its first token"
    why: "Restarting at the same token would fail the same way, and in this parser would loop."
  - text: "Memory corruption; the sanitizer would flag it"
    why: "These are logic errors in the parser's position, not memory errors."
explain: "A lost parser invents errors that are only consequences of the first. Panic mode skips to a point where a new statement can start, which is just after the next `;` here."
```

```quiz
id: progress-trace
question: "`parse_stmt` fails on the input `;;;`, with the current token the first `;`. `synchronize` consumes tokens until it passes a `;`. How many errors are reported, and does the loop terminate?"
options:
  - text: "Three: each `;` is an empty statement that fails, `synchronize` consumes exactly that one, and the loop ends at the end of input"
    correct: true
    why: "At each `;`, parse_expr reports `expected an expression but found ';'` without consuming it, and synchronize consumes that `;` and returns."
  - text: "One, and then it loops forever on the second `;`"
    why: "synchronize always consumes the current token first, so every pass makes progress."
  - text: "Zero: an empty statement is valid"
    why: "The grammar says a statement is an expression followed by `;`, so an empty one is a syntax error."
  - text: "Undefined behaviour: the lexer reads past the end of the string"
    why: "The lexer never advances past the terminating NUL, so reading at the end is safe."
explain: "Each `;` fails as an expression and is consumed by `synchronize`, which is how the loop always terminates. Three errors, one per token."
```

## Write the recovery

```task
id: write-synchronize
title: Write synchronize
goal: |
  In `~/lab/parsing/recover`, `parser.c` parses programs of `expr ;` statements and records
  errors, but its `synchronize` consumes only one token, so a broken statement produces extra
  errors and a bogus statement (run `./prog < bad.calc` after building to see it). Rewrite
  `synchronize` so that it skips tokens up to and including the next `;`, stopping at the end
  of input. It must always consume at least the current token unless that token is the end of
  input.

  Build with `gcc -std=c23 -Wall -Wextra arena.c lexer.c parser.c ast.c main.c -lm -o prog`
  and check `./prog < bad.calc`: it should report three errors and evaluate two statements.
hints:
  - "A loop `while (p->tok.kind != TOK_EOF)` that saves the kind, calls `next(p)`, and returns when the saved kind was `TOK_SEMI`."
  - "Consume first, then test: that is what guarantees progress."
folder: /home/learner/lab/parsing/recover
setup: |
  @include shared/recover.sh
  prepare_recover
checks:
  - name: three mistakes, three messages, two good statements
    run: |
      cy-test /home/learner/lab/parsing/recover <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      CY_TEST(three_errors) {
          arena a = arena_new(1024);
          node *stmts[16];
          diag_list d;
          size_t n = parse_program(&a, "1 + 2;\n3 * ;\n4 + (5 6);\n7 @ 8;\n9;\n", stmts, 16, &d);
          CY_ASSERT_EQ(n, 2);
          CY_ASSERT(ast_eval(stmts[0]) == 3);
          CY_ASSERT(ast_eval(stmts[1]) == 9);
          CY_ASSERT_EQ(d.count, 3);
          CY_ASSERT_EQ(d.items[0].line, 2);
          CY_ASSERT_EQ(d.items[0].col, 5);
          CY_ASSERT_STR(d.items[0].msg, "expected an expression but found ';'");
          CY_ASSERT_EQ(d.items[1].line, 3);
          CY_ASSERT_EQ(d.items[1].col, 8);
          CY_ASSERT_STR(d.items[1].msg, "expected ')' but found '6'");
          CY_ASSERT_EQ(d.items[2].line, 4);
          CY_ASSERT_EQ(d.items[2].col, 3);
          arena_free(&a);
      }
      T
    expect: ok
  - name: the broken part of a statement is skipped, and the end of input is safe
    run: |
      cy-test /home/learner/lab/parsing/recover <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "parser.h"
      CY_TEST(skip_to_semicolon) {
          arena a = arena_new(1024);
          node *stmts[16];
          diag_list d;
          size_t n = parse_program(&a, "1 + + 2 * 3; 4;", stmts, 16, &d);
          CY_ASSERT_EQ(n, 1);
          CY_ASSERT(ast_eval(stmts[0]) == 4);
          CY_ASSERT_EQ(d.count, 1);
          CY_ASSERT_EQ(d.items[0].col, 5);
          n = parse_program(&a, "1 +", stmts, 16, &d);
          CY_ASSERT_EQ(n, 0);
          CY_ASSERT_STR(d.items[0].msg, "expected an expression but found end of input");
          n = parse_program(&a, "(1 + 2", stmts, 16, &d);
          CY_ASSERT_STR(d.items[0].msg, "expected ')' but found end of input");
          n = parse_program(&a, "1; 2", stmts, 16, &d);
          CY_ASSERT_EQ(n, 1);
          CY_ASSERT_EQ(d.count, 1);
          n = parse_program(&a, "", stmts, 16, &d);
          CY_ASSERT_EQ(n + (size_t)d.count, 0);
          arena_free(&a);
      }
      T
    expect: ok
  - name: a flood of errors stays inside the list
    run: |
      cy-test /home/learner/lab/parsing/recover <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "parser.h"
      CY_TEST(flood) {
          arena a = arena_new(1024);
          node *stmts[4];
          diag_list d;
          char src[200] = "1 + + 2; 3;";
          for (int i = 0; i < 40; i++) strcat(src, ") ;");
          size_t n = parse_program(&a, src, stmts, 4, &d);
          CY_ASSERT_EQ(n, 1);
          CY_ASSERT_EQ(d.count, MAX_DIAGS);
          arena_free(&a);
      }
      T
    expect: ok
  - name: the program reports the errors and the good statements
    run: cy-run /home/learner/lab/parsing/recover < /home/learner/lab/parsing/recover/bad.calc
    expect: |
      2:5: error: expected an expression but found ';'
      3:8: error: expected ')' but found '6'
      4:3: error: expected ';' but found the character '@'
      (+ 1 2) = 3
      9 = 9
      2 statements, 3 errors
solution: |
  cd /home/learner/lab/parsing/recover
  cat > parser.c <<'C'
  #include <stdio.h>
  #include "parser.h"

  typedef struct {
      arena     *a;
      lexer      lx;
      token      tok;
      diag_list *diags;
  } parser;

  static void next(parser *p) { p->tok = lex_next(&p->lx); }

  /* How a token reads in a message: 'text', "end of input", or the stray character. */
  static void describe(const token *t, char *buf, size_t n) {
      if (t->kind == TOK_EOF) snprintf(buf, n, "end of input");
      else if (t->kind == TOK_ERROR && t->len == 1) snprintf(buf, n, "the character '%c'", t->start[0]);
      else if (t->kind == TOK_ERROR) snprintf(buf, n, "an invalid token");
      else snprintf(buf, n, "'%.*s'", (int)t->len, t->start);
  }

  static void error_at(parser *p, const token *t, const char *expected) {
      if (p->diags->count == MAX_DIAGS) return;
      diag *d = &p->diags->items[p->diags->count++];
      char found[40];
      describe(t, found, sizeof found);
      d->line = t->line;
      d->col = t->col;
      snprintf(d->msg, sizeof d->msg, "expected %s but found %s", expected, found);
  }

  static bool infix_bp(tok_kind k, int *lbp, int *rbp) {
      switch (k) {
      case TOK_PLUS:
      case TOK_MINUS: *lbp = 1; *rbp = 2; return true;
      case TOK_STAR:
      case TOK_SLASH: *lbp = 3; *rbp = 4; return true;
      case TOK_CARET: *lbp = 8; *rbp = 7; return true;
      default:        return false;
      }
  }

  #define PREFIX_BP 5

  static node *new_node(parser *p, node_kind kind, const token *at) {
      node *n = ARENA_NEW(p->a, node);
      if (n) {
          n->kind = kind;
          n->line = at->line;
          n->col = at->col;
      }
      return n;
  }

  /* Every parse function returns nullptr after reporting an error, and the callers above it pass
   * the nullptr up without reporting again: one mistake, one message. */
  static node *parse_expr(parser *p, int min_bp) {
      token t = p->tok;
      node *lhs;
      if (t.kind == TOK_NUMBER) {
          next(p);
          lhs = new_node(p, NODE_NUM, &t);
          if (lhs) lhs->num = t.number;
      } else if (t.kind == TOK_LPAREN) {
          next(p);
          lhs = parse_expr(p, 0);
          if (!lhs) return nullptr;
          if (p->tok.kind != TOK_RPAREN) {
              error_at(p, &p->tok, "')'");
              return nullptr;
          }
          next(p);
      } else if (t.kind == TOK_MINUS) {
          next(p);
          node *operand = parse_expr(p, PREFIX_BP);
          if (!operand) return nullptr;
          lhs = new_node(p, NODE_UNARY, &t);
          if (lhs) { lhs->unary.op = TOK_MINUS; lhs->unary.operand = operand; }
      } else {
          error_at(p, &t, "an expression");   /* the bad token is not consumed */
          return nullptr;
      }

      while (lhs) {
          int lbp, rbp;
          if (!infix_bp(p->tok.kind, &lbp, &rbp) || lbp < min_bp) break;
          token op = p->tok;
          next(p);
          node *rhs = parse_expr(p, rbp);
          if (!rhs) return nullptr;
          node *n = new_node(p, NODE_BINARY, &op);
          if (!n) return nullptr;
          n->binary.op = op.kind;
          n->binary.lhs = lhs;
          n->binary.rhs = rhs;
          lhs = n;
      }
      return lhs;
  }

  /* stmt = expr ";" */
  static node *parse_stmt(parser *p) {
      node *e = parse_expr(p, 0);
      if (!e) return nullptr;
      if (p->tok.kind != TOK_SEMI) {
          error_at(p, &p->tok, "';'");
          return nullptr;
      }
      next(p);
      return e;
  }

  /* Skip to just past the next ";" so the next statement starts clean. */
  static void synchronize(parser *p) {
      while (p->tok.kind != TOK_EOF) {
          tok_kind k = p->tok.kind;
          next(p);
          if (k == TOK_SEMI) return;
      }
  }

  size_t parse_program(arena *a, const char *src, node **stmts, size_t max, diag_list *diags) {
      parser p = { .a = a, .diags = diags };
      diags->count = 0;
      lex_init(&p.lx, src);
      next(&p);
      size_t n = 0;
      while (p.tok.kind != TOK_EOF) {
          node *s = parse_stmt(&p);
          if (s) {
              if (n < max) stmts[n++] = s;
          } else {
              synchronize(&p);
          }
      }
      return n;
  }
  C
  gcc -std=c23 -Wall -Wextra arena.c lexer.c parser.c ast.c main.c -lm -o prog
  ./prog < bad.calc
```

````mistakes
**Recording errors with no limit.** The diagnostic list is a fixed array. A parser that appends
a diagnostic for every error without checking the count writes past the end of the array on the
seventeenth. Remove the `if (p->diags->count == MAX_DIAGS) return;` line, feed it twenty broken
statements, and the AddressSanitizer reports it:

```console
$ awk 'BEGIN{for(i=0;i<20;i++)print ");"}' | ./prog
=================================================================
==83491==ERROR: AddressSanitizer: stack-buffer-overflow on address 0x7b26e44f0914 at pc 0x55f0736e3ca3 bp 0x7ffd7d783d60 sp 0x7ffd7d783d50
WRITE of size 4 at 0x7b26e44f0914 thread T0
    #0 0x55f0736e3ca2 in error_at /home/learner/cap/l5a/parser.c:26
    #1 0x55f0736e45f0 in parse_expr /home/learner/cap/l5a/parser.c:78
    #2 0x55f0736e4a98 in parse_stmt /home/learner/cap/l5a/parser.c:101
```

The array lives on the caller's stack, so this is a `stack-buffer-overflow`, the `WRITE` is the
`d->line = t->line` store into a slot past the end, and the stack shows the whole parse that
led to it. Bad input is exactly the input a parser exists for, so every fixed-size buffer in it
needs its bound checked where it is filled.

**Reporting at every level.** If `parse_atom` reports an error and then `parse_expr`, which
called it, reports "expected an expression" again because it got `nullptr` back, one mistake
becomes several lines. The convention that fixes it is the one above: report where the problem
is found, and pass `nullptr` up silently.
````
