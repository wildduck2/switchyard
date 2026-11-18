---
id: pratt
title: "Pratt parsing"
summary: "Parse expressions with any number of precedence levels using one function and a table of binding powers, and get right-associative operators and unary minus almost for free."
minutes: 20
objectives:
  - Describe an operator by a pair of binding powers and say what the pair decides
  - Write the Pratt loop and read it as "keep going while the next operator binds tighter"
  - Add a right-associative operator and a prefix operator by changing the table and one case
sources:
  - title: "Simple but Powerful Pratt Parsing"
    url: https://matklad.github.io/2020/04/13/simple-but-powerful-pratt-parsing.html
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
  - title: "pow(3)"
    url: https://man7.org/linux/man-pages/man3/pow.3.html
resources:
  - title: "Top Down Operator Precedence (Pratt, 1973)"
    url: https://tdop.github.io/
    kind: article
    note: "The original paper's technique, which this lesson's loop is a small version of."
  - title: "Pratt Parsers: Expression Parsing Made Easy"
    url: https://journal.stuffwithstuff.com/2011/03/19/pratt-parsers-expression-parsing-made-easy/
    kind: article
    note: "The same idea with the bookkeeping spelled out, from the author of Crafting Interpreters."
---

Recursive descent gets expensive in one place: precedence. Each level of operator precedence
is a rule, and a rule is a function. A language like C has fifteen levels of binary operators,
so a hand-written recursive-descent parser for it has fifteen near-identical functions, and
adding an operator in the middle means adding a function and re-wiring the ones around it.
**Pratt parsing** (also called precedence climbing) handles all the binary operators in one
function by moving the precedence out of the code and into a table. It is how many real parsers
are written, and it is shorter than it looks.

## Binding power

Give every infix operator two numbers, its **binding powers**: how hard it pulls on the operand
to its left, and how hard it pulls on the operand to its right. A higher number means it holds
on tighter. This table is the whole precedence and associativity of the language:

```text
operator    left   right
+  -          1      2
*  /          3      4
^              8      7        (prefix -  has binding power 5)
```

Two things are encoded in it. Precedence is the size of the numbers: `*` (3, 4) is higher than
`+` (1, 2), so `*` wins the operand between them. Associativity is the *order* inside a pair.
When the right number is larger than the left, as in `+` (1, 2), the operator on the right of
an operand has a weaker left pull than the one on its left has right pull, so
`1 - 2 - 3` groups as `(1 - 2) - 3`. When the right is smaller, as in `^` (8, 7), the
opposite happens and `2 ^ 3 ^ 2` groups as `2 ^ (3 ^ 2)`: exponentiation is right-associative.

In C the table is one function:

```c
static bool infix_bp(tok_kind k, int *lbp, int *rbp) {
    switch (k) {
    case TOK_PLUS:
    case TOK_MINUS: *lbp = 1; *rbp = 2; return true;
    case TOK_STAR:
    case TOK_SLASH: *lbp = 3; *rbp = 4; return true;
    case TOK_CARET: *lbp = 8; *rbp = 7; return true;
    default:        return false;   /* not an infix operator */
    }
}
```

It returns `false` for any token that is not an infix operator, which is how the parser tells
"the expression ends here" from "the expression continues".

## The loop

The parser is one function that takes a **minimum binding power**. Its meaning is: parse an
expression, but stop in front of any operator that binds less tightly than this number. The
caller says how tightly it wants to hold on to what is already parsed.

```c
static double parse_expr(parser *p, int min_bp) {
    token t = p->tok;
    next(p);
    double lhs;
    if (t.kind == TOK_NUMBER) {
        lhs = t.number;
    } else if (t.kind == TOK_LPAREN) {
        lhs = parse_expr(p, 0);
        if (p->tok.kind != TOK_RPAREN) { fail(p, "expected ')'"); return 0; }
        next(p);
    } else {
        fail(p, "expected an expression");
        return 0;
    }

    for (;;) {
        int lbp, rbp;
        if (p->err || !infix_bp(p->tok.kind, &lbp, &rbp) || lbp < min_bp) break;
        tok_kind op = p->tok.kind;
        next(p);
        double rhs = parse_expr(p, rbp);
        lhs = apply(op, lhs, rhs);
    }
    return lhs;
}
```

The first half reads one **atom**: a number, or a parenthesised expression (which restarts with
`min_bp` 0, because inside parentheses anything goes). The `for` loop is the Pratt loop.
Look at the next token: if it is not an operator, or its left binding power is lower than
`min_bp`, stop and return what we have. Otherwise consume it, parse its right operand by
recursing with the operator's *right* binding power as the new minimum, and fold the two into
`lhs`.

Walk `2 + 3 * 4` through it. The top call has `min_bp` 0 and reads `2`. It sees `+` with
left power 1, which is at least 0, so it takes it and recurses for the right side with minimum 2.
That call reads `3` and sees `*` with left power 3, at least 2, so it takes `*` too and
gets `4`: the inner call returns 12. Back in the top call, `lhs` becomes `2 + 12`. Now
`2 * 3 + 4`: the recursive call for the right side of `*` has minimum 4, reads `3`, and sees
`+` with left power 1, lower than 4, so it stops and returns 3. The `*` is done first, and
the top loop then picks up `+ 4`. One function, and the table decided everything.

```console
$ gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -lm -o prog
$ ./prog "2 + 3 * 4"
14
$ ./prog "10 - 4 - 3"
3
$ ./prog "2 ^ 3 ^ 2"
512
$ ./prog "-2 ^ 2"
-4
$ ./prog "2 ^ -1"
0.5
$ ./prog "2 * -3 ^ 2"
-18
$ ./prog "(1 + 2) * 3"
9
$ ./prog "1 + * 2"
error: expected an expression
```

`2 ^ 3 ^ 2` is 512, which is `2 ^ 9`: the pair (8, 7) grouped it to the right. The three lines
with a minus show the **prefix** operator, which is a small addition to the first half of the
function.

## Prefix operators

A prefix operator is handled where the atom is read: if the first token is `-`, consume it and
parse the operand with the operator's own binding power as the minimum, then negate:

```c
#define PREFIX_BP 5   /* looser than ^, tighter than * and / */

    } else if (t.kind == TOK_MINUS) {
        lhs = -parse_expr(p, PREFIX_BP);
```

Choosing 5 is a decision about the language. The operand parse keeps going over any operator
whose left power is at least 5, so it swallows `^` (8) but stops at `*` (3) and `+` (1).
That is why `-2 ^ 2` is `-(2 ^ 2)` = -4, which is what mathematics writes, and why
`2 * -3 ^ 2` is `2 * (-(3 ^ 2))` = -18. Move the number and you move the meaning, which is
exactly the kind of choice a language designer makes, and here it is one digit.

Compare the cost with recursive descent. Adding `^` there is a new rule between `unary` and
`atom`, a new function, and a rewired call. Here it is one line in the table and one line in
`apply`. Adding `%` or a comparison is the same.

```quiz
id: pratt-assoc
question: "Which pair of binding powers makes an operator right-associative, so that `a ^ b ^ c` groups as `a ^ (b ^ c)`?"
options:
  - text: "A left power higher than its right power, such as (8, 7)"
    correct: true
    why: "The second `^` pulls left harder (8) than the first one's right-hand parse requires (7), so it is taken inside the right operand."
  - text: "A right power higher than its left power, such as (7, 8)"
    why: "That is the left-associative shape, like `+` at (1, 2): the right operand stops before the next same operator."
  - text: "Equal powers, such as (5, 5)"
    why: "Equal powers are ambiguous in this scheme; one side has to win, so the pair must differ."
  - text: "A negative power on the right"
    why: "Powers are just comparison numbers; associativity comes from which side is larger."
explain: "In the loop, the next operator is taken when its left power is at least the current minimum, and the minimum is the previous operator's right power. For (8, 7) the next `^` has 8, which is at least 7, so it nests on the right."
```

```quiz
id: pratt-trace
question: "With the table above and prefix minus at 5, what does `./prog \"1 - 2 - 3\"` print, and is anything undefined?"
options:
  - text: "-4: it groups as (1 - 2) - 3, and nothing is undefined"
    correct: true
    why: "`-` is (1, 2), so the recursive call for 2 stops at the second `-` (left power 1 is below its minimum 2) and the top loop folds left."
  - text: "2: it groups as 1 - (2 - 3)"
    why: "That is what a right-associative pair such as (2, 1) would give; `-` is (1, 2)."
  - text: "-3: the prefix minus applies to the 2"
    why: "A prefix minus is only read where an operand is expected; here the minus follows an operand, so it is binary."
  - text: "It is undefined behaviour, because the minus appears twice"
    why: "Repeating an operator is ordinary input; the parser's grammar is well defined."
explain: "Equal operators of left-associative shape fold to the left: 1 - 2 = -1, then -1 - 3 = -4."
```

## Add ^ and unary minus

```task
id: pratt-caret-neg
title: Add ^ and unary minus
goal: |
  In `~/lab/parsing/calc-pratt`, `parser.c` is a Pratt calculator for `+ - * /`. Teach it two
  more things:

  - `^` for exponentiation, binding tighter than `*` and right-associative
    (left power 8, right power 7; use `pow` from `<math.h>`);
  - a prefix `-`, binding looser than `^` and tighter than `*` (power 5), so that
    `-2 ^ 2` is -4.

  Add the `TOK_CARET` case to `infix_bp` and to `apply`, and a `TOK_MINUS` branch where the atom
  is read. The folder has an `ldflags` file holding `-lm`, which the graders and your build
  need to link `pow`. Check it with
  `gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -lm -o prog && ./prog "2 ^ 3 ^ 2"`.
hints:
  - "In `infix_bp`, add `case TOK_CARET: *lbp = 8; *rbp = 7; return true;`."
  - "In `apply`, add `case TOK_CARET: return pow(l, r);`."
  - "Where the atom is read, add `else if (t.kind == TOK_MINUS) { lhs = -parse_expr(p, PREFIX_BP); }` before the final `else`."
folder: /home/learner/lab/parsing/calc-pratt
setup: |
  @include shared/pratt.sh
  prepare_pratt
checks:
  - name: "^ is right-associative and binds tighter than *"
    run: |
      cy-test /home/learner/lab/parsing/calc-pratt <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      #define OK(src, want) do { double v = 0; const char *e = nullptr; \
          CY_ASSERT(calc(src, &v, &e)); CY_ASSERT(v == (want)); } while (0)
      CY_TEST(caret) {
          OK("2 ^ 3", 8);
          OK("2 ^ 3 ^ 2", 512);
          OK("2 * 3 ^ 2", 18);
          OK("2 ^ 3 * 2", 16);
          OK("(2 ^ 3) ^ 2", 64);
          OK("1 + 2 ^ 2 * 3", 13);
      }
      T
    expect: ok
  - name: unary minus sits between ^ and *
    run: |
      cy-test /home/learner/lab/parsing/calc-pratt <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      #define OK(src, want) do { double v = 0; const char *e = nullptr; \
          CY_ASSERT(calc(src, &v, &e)); CY_ASSERT(v == (want)); } while (0)
      CY_TEST(prefix) {
          OK("-2 ^ 2", -4);
          OK("2 ^ -1", 0.5);
          OK("-(1 + 2) * 3", -9);
          OK("2 * -3 ^ 2", -18);
          OK("--5", 5);
          OK("10 - 4 - 3", 3);
          OK("2 + 3 * 4", 14);
      }
      T
    expect: ok
  - name: bad input is still rejected
    run: |
      cy-test /home/learner/lab/parsing/calc-pratt <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      CY_TEST(errors) {
          double v = 0;
          const char *e = nullptr;
          CY_ASSERT(calc("2 ^ 2", &v, &e) && v == 4);
          CY_ASSERT(!calc("2 ^", &v, &e));
          CY_ASSERT(!calc("^ 2", &v, &e));
          CY_ASSERT(!calc("(2 ^ 2", &v, &e));
          CY_ASSERT(!calc("2 2", &v, &e));
      }
      T
    expect: ok
  - name: the calculator prints the answer
    run: cy-run /home/learner/lab/parsing/calc-pratt "2 ^ 3 ^ 2"
    expect: "512"
solution: |
  cd /home/learner/lab/parsing/calc-pratt
  cat > parser.c <<'C'
  #include <math.h>
  #include "parser.h"
  
  typedef struct {
      lexer       lx;
      token       tok;   /* the lookahead */
      const char *err;
  } parser;
  
  static void next(parser *p) { p->tok = lex_next(&p->lx); }
  
  static void fail(parser *p, const char *msg) {
      if (!p->err) p->err = msg;
  }
  
  /* How hard each infix operator pulls on its left and right operand. A higher number binds
   * tighter; right > left makes the operator left-associative, left > right makes it right. */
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
  
  #define PREFIX_BP 5   /* unary minus: looser than ^, tighter than * and / */
  
  static double apply(tok_kind op, double l, double r) {
      switch (op) {
      case TOK_PLUS:  return l + r;
      case TOK_MINUS: return l - r;
      case TOK_STAR:  return l * r;
      case TOK_SLASH: return l / r;
      case TOK_CARET: return pow(l, r);
      default:        return 0;
      }
  }
  
  static double parse_expr(parser *p, int min_bp) {
      token t = p->tok;
      next(p);
      double lhs;
      if (t.kind == TOK_NUMBER) {
          lhs = t.number;
      } else if (t.kind == TOK_LPAREN) {
          lhs = parse_expr(p, 0);
          if (p->tok.kind != TOK_RPAREN) {
              fail(p, "expected ')'");
              return 0;
          }
          next(p);
      } else if (t.kind == TOK_MINUS) {
          lhs = -parse_expr(p, PREFIX_BP);
      } else {
          fail(p, "expected an expression");
          return 0;
      }
  
      for (;;) {
          int lbp, rbp;
          if (p->err || !infix_bp(p->tok.kind, &lbp, &rbp) || lbp < min_bp) break;
          tok_kind op = p->tok.kind;
          next(p);
          double rhs = parse_expr(p, rbp);
          lhs = apply(op, lhs, rhs);
      }
      return lhs;
  }
  
  bool calc(const char *src, double *out, const char **err) {
      parser p = { .err = nullptr };
      lex_init(&p.lx, src);
      next(&p);
      double v = parse_expr(&p, 0);
      if (!p.err && p.tok.kind != TOK_EOF) fail(&p, "unexpected input after the expression");
      if (p.err) {
          if (err) *err = p.err;
          return false;
      }
      *out = v;
      return true;
  }
  C
  gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -lm -o prog
  ./prog "2 ^ 3 ^ 2"
```

````mistakes
**Using `pow` and forgetting the math library.** On Linux the math functions live in a
separate library, `libm`, that you ask for with `-lm` *at the end* of the command. Without
it the program compiles and then fails to link. GCC reports it through the linker:

```console
$ gcc -std=c23 -Wall -Wextra lexer.c parser.c main.c -o prog
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccVtE9dc.o: in function `apply':
parser.c:(.text+0x1de): undefined reference to `pow'
collect2: error: ld returned 1 exit status
```

Clang's message is the same linker error with a different last line, naming itself as the
tool that gave up:

```console
$ clang -std=c23 -Wall -Wextra lexer.c parser.c main.c -o prog
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/parser-20594f.o: in function `apply':
parser.c:(.text+0x399): undefined reference to `pow'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

`undefined reference` is always the linker, not the compiler: the code was fine, and a
library was missing. Add `-lm` after the source files.

**Getting the pair backwards.** Writing `^` as `*lbp = 7; *rbp = 8;` compiles and runs, and
quietly makes exponentiation left-associative, so `2 ^ 3 ^ 2` prints 64. Nothing warns, because
the table is just numbers. When an operator groups the wrong way, look at the pair first.
````
