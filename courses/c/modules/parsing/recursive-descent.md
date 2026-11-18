---
id: recursive-descent
title: "Recursive descent"
summary: "Turn a grammar into code by writing one function per rule, use loops for repetition to keep operators left-associative, and avoid the left-recursion trap."
minutes: 20
objectives:
  - Write a grammar as rules and map each rule to one C function
  - Use a loop, not recursion, for a repeated operator so that 10 - 4 - 3 is 3
  - Recognise left recursion and the stack overflow it causes
sources:
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
  - title: "Modern C, 3rd edition: Functions"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC: Warning options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "Recursive descent parser (Wikipedia)"
    url: https://en.wikipedia.org/wiki/Recursive_descent_parser
    kind: article
    note: The technique's history and the left-recursion limitation, with a short worked example.
---

A lexer gives you tokens; a **parser** gives them structure. `2 + 3 * 4` is five tokens in a
row, but it means `2 + (3 * 4)`, and the grammar of the language is what says so. The oldest
way to turn a grammar into a program, and still the way many real compilers and config readers
are written, is **recursive descent**: one function per grammar rule, each function calling the
functions for the rules it contains. There is no table and no generator, just C functions that
look like the grammar. This lesson builds a calculator on the lexer from the last one.

## A grammar is a set of rules

A grammar says what a valid input looks like. Each **rule** names a piece of the language and
says what it is made of. Here is arithmetic, written in a notation where `{ ... }` means "zero
or more times" and `|` means "or":

```text
expr   = term { ("+" | "-") term }
term   = unary { ("*" | "/") unary }
unary  = "-" unary | atom
atom   = NUMBER | "(" expr ")"
```

Read `expr` aloud: an expression is a term, followed by any number of `+ term` or `- term`.
The rule order is the precedence. `*` and `/` live in `term`, one level below `+` and `-` in
`expr`, so a term is always finished before the `expr` loop sees the next `+`. That is how
`2 + 3 * 4` ends up as `2 + (3 * 4)`: the `3 * 4` is one term. Parentheses restart the whole
thing from the top, because `atom` calls `expr`.

## One function per rule

Each rule becomes a function that **consumes** the tokens of its rule and returns the value.
The parser keeps one token of **lookahead**: the token it is looking at but has not consumed.
Looking at that one token is enough to choose between alternatives.

```c
typedef struct {
    lexer       lx;
    token       tok;   /* the lookahead: the token we are looking at, not yet consumed */
    const char *err;   /* the first error, or nullptr */
} parser;

static void next(parser *p) { p->tok = lex_next(&p->lx); }
```

`next` consumes the current token and reads the following one. The simplest rule is `atom`: it
looks at the lookahead and picks an alternative.

```c
/* atom = NUMBER | "(" expr ")" */
static double parse_atom(parser *p) {
    if (p->tok.kind == TOK_NUMBER) {
        double v = p->tok.number;
        next(p);
        return v;
    }
    if (p->tok.kind == TOK_LPAREN) {
        next(p);
        double v = parse_expr(p);
        if (p->tok.kind != TOK_RPAREN) {
            fail(p, "expected ')'");
            return 0;
        }
        next(p);
        return v;
    }
    fail(p, "expected a number or '('");
    return 0;
}
```

Here the "recursive" in recursive descent shows: `parse_atom` calls `parse_expr`, which calls
`parse_term`, which calls `parse_unary`, which calls `parse_atom` again. The C call stack *is*
the parse: while parsing `(1 + (2 * 3))`, the stack holds one frame per open parenthesis, plus
the rule functions between them. The input's nesting depth becomes the program's stack depth,
which is a fact a later lesson turns into a safety rule.

`unary` is the same idea: a leading minus consumes itself and recurses, so `--4` works.

```c
/* unary = "-" unary | atom */
static double parse_unary(parser *p) {
    if (p->tok.kind == TOK_MINUS) {
        next(p);
        return -parse_unary(p);
    }
    return parse_atom(p);
}
```

## Repetition is a loop

The `{ ... }` in a rule becomes a `while` loop in the function. This is the part that is easy to
get wrong, and it is worth doing exactly. `term` parses one `unary`, then as long as the
lookahead is `*` or `/` it consumes the operator and parses another:

```c
/* term = unary { ("*" | "/") unary } */
static double parse_term(parser *p) {
    double v = parse_unary(p);
    while (!p->err && (p->tok.kind == TOK_STAR || p->tok.kind == TOK_SLASH)) {
        tok_kind op = p->tok.kind;
        next(p);
        double rhs = parse_unary(p);
        v = op == TOK_STAR ? v * rhs : v / rhs;
    }
    return v;
}
```

The accumulator `v` is folded left to right: after each operator the running result becomes the
left operand of the next. That makes the operators **left-associative**, which is what you
expect: `10 - 4 - 3` is `(10 - 4) - 3`, which is 3, not `10 - (4 - 3)`, which is 9. `expr` is
the same function with `+` and `-` and `parse_term` as its operand. The entry point parses one
expression and then insists the input is finished, so `1 2` is an error and not `1`:

```c
bool calc(const char *src, double *out, const char **err) {
    parser p = { .err = nullptr };
    lex_init(&p.lx, src);
    next(&p);
    double v = parse_expr(&p);
    if (!p.err && p.tok.kind != TOK_EOF) fail(&p, "unexpected input after the expression");
    /* ... report err, or store v in *out ... */
}
```

Run it on a few inputs:

```console
$ gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -o prog
$ ./prog "2 + 3 * 4"
14
$ ./prog "10 - 4 - 3"
3
$ ./prog "8 / 2 / 2"
2
$ ./prog "-(1 + 2) * 3"
-9
$ ./prog "2 + * 3"
error: expected a number or '('
$ ./prog "(1 + 2"
error: expected ')'
$ ./prog "1 2"
error: unexpected input after the expression
```

The first four are arithmetic done in the right order. The last three show the parser rejecting
input the grammar does not allow, each with the rule that failed. `while (!p->err && ...)` in
each loop stops the loops as soon as an error is recorded, so one mistake does not produce a
cascade of follow-ups; the lesson on error recovery makes that deliberate.

## The one thing recursive descent cannot do

Some grammars are written with the repetition on the *left*, because it reads naturally:

```text
expr = expr "+" term | term
```

"An expression is an expression, a plus, and a term." As a function, the first thing `parse_expr`
has to do is parse an `expr`, so its first action is to call itself with no input consumed in
between. That is **left recursion**, and it never terminates:

```c
static double parse_expr(parser *p) {
    double v = parse_expr(p);       /* nothing consumed: the same call again */
    if (p->tok.kind == TOK_PLUS) {
        next(p);
        v += parse_term(p);
    }
    return v;
}
```

The rule for recursive descent is that a function must consume a token, or look at one, before
it recurses on the same rule. The loop form of `expr` is exactly how you rewrite a left
recursive rule so that it obeys that. Both compilers see this one coming, which is worth
knowing: it is one of the few infinite loops they will tell you about at compile time.

```quiz
id: loop-or-recursion
question: "A student writes `expr = term [ ('+' | '-') expr ]` as a function that parses a term, then if it sees `+` or `-` consumes it and returns `term OP parse_expr()`. What does it compute for `10 - 4 - 3`?"
options:
  - text: "9, because the right-hand recursion groups it as 10 - (4 - 3)"
    correct: true
    why: The recursive call parses `4 - 3` first, so the operators fold right to left.
  - text: "3, because subtraction is left-associative in C"
    why: Associativity comes from how the parser groups tokens, and this one groups to the right.
  - text: "It never terminates, because it is left recursive"
    why: The recursion is on the right, after a token has been consumed, so it terminates.
  - text: "A syntax error, because `-` appears twice"
    why: The grammar allows any number of operators; the parse succeeds with the wrong grouping.
explain: "Recursing on the right-hand side after the operator makes the operators right-associative: `4 - 3` is evaluated first. Folding in a `while` loop is what gives 10 - 4 - 3 = 3."
```

```quiz
id: left-recursion-diag
question: "Both GCC and Clang warn about `static double parse_expr(parser *p) { double v = parse_expr(p); ... }` under `-Wall`. Which warning?"
options:
  - text: "-Winfinite-recursion: all paths through the function call itself"
    correct: true
    why: The first statement calls the function again, so no path returns before recursing.
  - text: "-Wreturn-type: control reaches the end of a non-void function"
    why: The function does return a value on its last line; the problem is that it is never reached.
  - text: "-Wunused-variable: `v` is never used"
    why: "`v` is used and returned; the warning is about the recursion."
  - text: "-Wuninitialized: `v` is used before it is set"
    why: "`v` is set from the call; the call just never finishes."
explain: "-Winfinite-recursion is in -Wall for both compilers. It spots a function whose every path calls itself, which is what a left-recursive rule becomes."
```

## Write the missing rules

```task
id: write-term-expr
title: Write term and expr
goal: |
  In `~/lab/parsing/calc-rd`, the lexer is finished and `parser.c` has `parse_atom` and
  `parse_unary` written. `parse_term` and `parse_expr` only call the rule below them, so
  `2 + 3` is rejected. Write both rules as loops, following the grammar above:

  ```
  term = unary { ("*" | "/") unary }
  expr = term { ("+" | "-") term }
  ```

  Keep the operators left-associative, and stop looping once `p->err` is set. Check it with
  `gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -o prog && ./prog "10 - 4 - 3"`.
hints:
  - "Parse the first operand, then `while` the lookahead is one of your operators: remember it, `next(p)`, parse another operand, fold it into the running value."
  - "The loop condition starts with `!p->err` so an error inside an operand ends the loop."
  - "`parse_expr` is `parse_term` with `+` and `-` in place of `*` and `/`."
folder: /home/learner/lab/parsing/calc-rd
setup: |
  @include shared/rd.sh
  prepare_rd
checks:
  - name: precedence, with parentheses and unary minus
    run: |
      cy-test /home/learner/lab/parsing/calc-rd <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      #define OK(src, want) do { double v = 0; const char *e = nullptr; \
          CY_ASSERT(calc(src, &v, &e)); CY_ASSERT(v == (want)); } while (0)
      CY_TEST(precedence) {
          OK("2 + 3 * 4", 14);
          OK("2 * 3 + 4", 10);
          OK("(2 + 3) * 4", 20);
          OK("-3 + 5", 2);
          OK("2 * -3", -6);
          OK("--4", 4);
          OK("  7  ", 7);
      }
      T
    expect: ok
  - name: operators are left-associative
    run: |
      cy-test /home/learner/lab/parsing/calc-rd <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      #define OK(src, want) do { double v = 0; const char *e = nullptr; \
          CY_ASSERT(calc(src, &v, &e)); CY_ASSERT(v == (want)); } while (0)
      CY_TEST(left_assoc) {
          OK("10 - 4 - 3", 3);
          OK("8 / 2 / 2", 2);
          OK("100 / 10 / 5", 2);
          OK("1 - 2 + 3 - 4", -2);
      }
      T
    expect: ok
  - name: syntax errors are rejected
    run: |
      cy-test /home/learner/lab/parsing/calc-rd <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      CY_TEST(errors) {
          double v = 0;
          const char *e = nullptr;
          CY_ASSERT(calc("1 + 1", &v, &e) && v == 2);
          CY_ASSERT(!calc("1 +", &v, &e));
          CY_ASSERT(!calc("(1 + 2", &v, &e));
          CY_ASSERT(!calc("2 3", &v, &e));
          CY_ASSERT(!calc(")", &v, &e));
          CY_ASSERT(!calc("", &v, &e));
          CY_ASSERT(!calc("3 * * 4", &v, &e));
      }
      T
    expect: ok
  - name: the calculator prints the right answer
    run: cy-run /home/learner/lab/parsing/calc-rd "2 + 3 * 4 - 10 / 5"
    expect: "12"
solution: |
  cd /home/learner/lab/parsing/calc-rd
  cat > parser.c <<'C'
  #include "parser.h"

  typedef struct {
      lexer       lx;
      token       tok;
      const char *err;
  } parser;

  static void next(parser *p) { p->tok = lex_next(&p->lx); }

  static void fail(parser *p, const char *msg) {
      if (!p->err) p->err = msg;
  }

  static double parse_expr(parser *p);
  static double parse_term(parser *p);

  /* atom = NUMBER | "(" expr ")" */
  static double parse_atom(parser *p) {
      if (p->tok.kind == TOK_NUMBER) {
          double v = p->tok.number;
          next(p);
          return v;
      }
      if (p->tok.kind == TOK_LPAREN) {
          next(p);
          double v = parse_expr(p);
          if (p->tok.kind != TOK_RPAREN) {
              fail(p, "expected ')'");
              return 0;
          }
          next(p);
          return v;
      }
      fail(p, "expected a number or '('");
      return 0;
  }

  /* unary = "-" unary | atom */
  static double parse_unary(parser *p) {
      if (p->tok.kind == TOK_MINUS) {
          next(p);
          return -parse_unary(p);
      }
      return parse_atom(p);
  }

  /* term = unary { ("*" | "/") unary } */
  static double parse_term(parser *p) {
      double v = parse_unary(p);
      while (!p->err && (p->tok.kind == TOK_STAR || p->tok.kind == TOK_SLASH)) {
          tok_kind op = p->tok.kind;
          next(p);
          double rhs = parse_unary(p);
          v = op == TOK_STAR ? v * rhs : v / rhs;
      }
      return v;
  }

  /* expr = term { ("+" | "-") term } */
  static double parse_expr(parser *p) {
      double v = parse_term(p);
      while (!p->err && (p->tok.kind == TOK_PLUS || p->tok.kind == TOK_MINUS)) {
          tok_kind op = p->tok.kind;
          next(p);
          double rhs = parse_term(p);
          v = op == TOK_PLUS ? v + rhs : v - rhs;
      }
      return v;
  }

  bool calc(const char *src, double *out, const char **err) {
      parser p = { .err = nullptr };
      lex_init(&p.lx, src);
      next(&p);
      double v = parse_expr(&p);
      if (!p.err && p.tok.kind != TOK_EOF) fail(&p, "unexpected input after the expression");
      if (p.err) {
          if (err) *err = p.err;
          return false;
      }
      *out = v;
      return true;
  }
  C
  gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -o prog
  ./prog "10 - 4 - 3"
```

````mistakes
**Writing the rule with recursion on the left.** The grammar `expr = expr "+" term` translates
to a function that calls itself first. Compiled with the AddressSanitizer, running it does not
hang: it runs out of stack, and the sanitizer says so.

```console
$ gcc -std=c23 -g -fsanitize=address lexer.c parser.c main.c -o prog
$ ./prog "1 + 2"
AddressSanitizer:DEADLYSIGNAL
=================================================================
==80955==ERROR: AddressSanitizer: stack-overflow on address 0x7ffd5c55dff8 (pc 0x55c29f3124d3 bp 0x7ffd5c55e010 sp 0x7ffd5c55dff0 T0)
    #0 0x55c29f3124d3 in parse_expr /home/learner/cap/l2bad/parser.c:51
    #1 0x55c29f3124e2 in parse_expr /home/learner/cap/l2bad/parser.c:52
    #2 0x55c29f3124e2 in parse_expr /home/learner/cap/l2bad/parser.c:52
```

The same frame repeats on the same line, which is the signature of unbounded recursion. The
compiler warned first, if you were reading. GCC:

```console
$ gcc -std=c23 -Wall -Wextra -c parser.c -o /dev/null
parser.c: In function 'parse_expr':
parser.c:51:15: warning: infinite recursion detected [-Winfinite-recursion]
   51 | static double parse_expr(parser *p) {
      |               ^~~~~~~~~~~
parser.c:52:16: note: recursive call
   52 |     double v = parse_expr(p);
      |                ^~~~~~~~~~~~~
```

Clang names the same flag, but marks the opening brace and says what is true of the function
as a whole:

```console
$ clang -std=c23 -Wall -Wextra -c parser.c -o /dev/null
parser.c:51:37: warning: all paths through this function will call itself [-Winfinite-recursion]
   51 | static double parse_expr(parser *p) {
      |                                     ^
1 warning generated.
```

The fix is always the same: turn the left recursion into a loop, as `parse_term` does.
````
