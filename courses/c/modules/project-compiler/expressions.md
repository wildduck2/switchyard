---
id: expressions
title: "Expressions"
summary: "Compile arithmetic and comparisons with the right precedence and associativity, using a stack machine that needs no register allocator."
minutes: 28
objectives:
  - Turn precedence and associativity into one function per level of the grammar
  - Evaluate a binary operator by parking the right operand on the stack and popping it into a register
  - Emit the instructions for division and for comparisons that produce 0 or 1
sources:
  - title: "Nora Sandler: Writing a C Compiler, part 3 (binary operators)"
    url: https://norasandler.com/2017/12/05/Write-a-Compiler-3.html
  - title: "cppreference: C operator precedence"
    url: https://en.cppreference.com/w/c/language/operator_precedence
  - title: "Intel 64 and IA-32 Architectures Software Developer's Manual"
    url: https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html
resources:
  - title: "Crafting Interpreters: parsing expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: book
    note: The recursive descent ladder this lesson uses, explained from first principles.
  - title: "x86-64 instruction reference"
    url: https://www.felixcloutier.com/x86/
    kind: reference
    note: idiv, cqo, cmp and setcc, with the flags each one reads and writes.
---

A program that returns a constant is a compiler only in the loosest sense. This lesson makes it
compile `return 1 + 2 * 3;` correctly, with the multiplication done first, and `return 1 < 2;`,
which yields a value rather than a branch. Two things are new: the parser has to know C's
precedence rules, and the generator has to evaluate an expression with only a handful of
registers.

## One function per level

You wrote precedence parsers in the parsing module, a Pratt table in one lesson and a ladder of
functions in another. The ladder is what the compiler uses here, because it makes the grammar
readable: each level of precedence is a function that calls the next tighter one.

```text
  equality      ==  !=            loosest
  relational    <   <=  >  >=
  additive      +   -
  multiplicative *  /
  unary         -   +
  primary       a number, or ( expression )     tightest
```

Each level parses one operand with the next level down, then loops while it sees one of its own
operators. The loop is what makes the operators *left-associative*: `10 - 2 - 3` is
`(10 - 2) - 3`, because after building the first subtraction the loop wraps it as the left child
of the second.

```text
  10 - 2 - 3                  1 + 2 * 3

       -                           +
      / \                         / \
     -   3                       1   *
    / \                             / \
  10   2                           2   3
```

The tree for `1 + 2 * 3` puts the multiplication below the addition because the additive
function asks the multiplicative one for each operand. Precedence is not a table the generator
consults; it is the shape of the tree, decided by which function is called from which.

## Evaluating a tree with one register

How do you compute `2 * 3` plus `1` with the machine's registers? A *register allocator* decides
which values live in which registers, and a good one is a project in itself. This compiler does
not have one. It uses a *stack machine*: every expression leaves its value in `%rax`, and a
binary operator uses the machine stack to hold the other operand while it computes the first.

```c
void gen_expr(struct Node *n) {
    if (n->kind == ND_NUM) {
        printf("  mov $%ld, %%rax\n", n->val);
        return;
    }
    if (n->kind == ND_NEG) {
        gen_expr(n->lhs);
        printf("  neg %%rax\n");
        return;
    }
    gen_expr(n->rhs);
    push();
    gen_expr(n->lhs);
    pop("%rdi");
    gen_binop(n);
}
```

The last four statements are the whole algorithm. Evaluate the right operand, which leaves its
value in `%rax`; `push` it; evaluate the left operand, which leaves its value in `%rax`; `pop` the
right one into `%rdi`. Now the left operand is in `%rax` and the right in `%rdi`, whatever the
subexpressions did in between, and `gen_binop` only has to combine them. The order matters for
`-` and `/`: the operation is `rax = rax - rdi`, which is left minus right.

Here is what that produces for `1 + 2 * 3`:

```console
$ cat tests/s2-prec.c; ./prog tests/s2-prec.c | head -n -1
// exit: 7
int main() { return 1+2*3; }
  .globl main
  .text
main:
  mov $3, %rax
  push %rax
  mov $2, %rax
  pop %rdi
  imul %rdi, %rax
  push %rax
  mov $1, %rax
  pop %rdi
  add %rdi, %rax
  ret
```

Read it as the tree. The addition's right operand is the whole `2 * 3`, so that is evaluated
first, and inside it the multiplication's right operand `3` goes first: load `3`, push it, load
`2`, pop the `3` into `%rdi`, and `imul` leaves 6 in `%rax`. The 6 is pushed while the `1` is
loaded, a second `pop` brings it into `%rdi`, and `add` finishes.

```console
$ ./prog tests/s2-prec.c > prec.s && x86_64-linux-gnu-gcc prec.s -o prec && cy-x86 ./prec; echo $?
7
```

It is slow code, with a push and a pop around every operator, and it is correct for any depth of
nesting, with no analysis. Optimizing compilers do the opposite. The first goal here is
correctness; the last lesson's output is not going to be fast.

## The operators

The part you write for the operators is `gen_binop`, which receives a node whose operands are
already in registers:

```c
#include "cc.h"

void gen_binop(struct Node *n) {
    if (n->kind == ND_ADD) {
        printf("  add %%rdi, %%rax\n");
    } else if (n->kind == ND_SUB) {
        printf("  sub %%rdi, %%rax\n");
    } else if (n->kind == ND_MUL) {
        printf("  imul %%rdi, %%rax\n");
    } else if (n->kind == ND_DIV) {
        printf("  cqo\n");
        printf("  idiv %%rdi\n");
    } else if (n->kind == ND_EQ || n->kind == ND_NE || n->kind == ND_LT || n->kind == ND_LE) {
        printf("  cmp %%rdi, %%rax\n");
        if (n->kind == ND_EQ)
            printf("  sete %%al\n");
        else if (n->kind == ND_NE)
            printf("  setne %%al\n");
        else if (n->kind == ND_LT)
            printf("  setl %%al\n");
        else
            printf("  setle %%al\n");
        printf("  movzbl %%al, %%eax\n");
    } else {
        error("unknown binary operator");
    }
}
```

`add`, `sub` and `imul` take two registers and write the second one, in AT&T syntax: the source
comes first and the destination last, so `sub %rdi, %rax` is `rax = rax - rdi`.

*Division* is the odd one out. `idiv` divides the 128-bit value in `rdx:rax` by its operand,
leaving the quotient in `rax`. To divide a 64-bit number you must first fill `rdx` with the
*sign* of `rax`, which is what `cqo` does. Leave it out and `rdx` holds whatever it held, and
the division either gives a wrong answer or raises a hardware exception:

```console
$ ./prog tests/s2-div.c | grep -v cqo > nocqo.s && x86_64-linux-gnu-gcc nocqo.s -o nocqo && cy-x86 ./nocqo; echo $?
Floating point exception (core dumped)
136
```

`136` is 128 plus 8, the shell's way of saying "killed by signal 8", `SIGFPE`. Despite the name,
x86 raises it for an integer quotient that does not fit in the result register. It is the same
signal you saw for dividing by zero.

*Comparisons* produce a value, 0 or 1, because in C a comparison is an `int`. `cmp %rdi, %rax`
subtracts without storing and sets the flags; `setl %al` writes 1 into the low byte of `rax` if
the "less" condition holds and 0 otherwise; `movzbl %al, %eax` clears the rest of the register.
The condition names are `sete`, `setne`, `setl` and `setle`; there are no `setg` or `setge` in the
compiler because the parser rewrites `a > b` as `b < a`.

```console
$ cat tests/s2-lt.c; ./prog tests/s2-lt.c | head -n -1
// exit: 1
int main() { return 1 < 2; }
  .globl main
  .text
main:
  mov $2, %rax
  push %rax
  mov $1, %rax
  pop %rdi
  cmp %rdi, %rax
  setl %al
  movzbl %al, %eax
  ret
```

The operand order in `cmp` is another place to trip: `cmp %rdi, %rax` compares `rax` against
`rdi`, so `setl` is "left less than right". The comparison nodes follow the same convention as
`-`, so the one trick works for all of them.

```quiz
id: expr-last-instruction
question: "For `return 1 + 2 * 3;` the compiler prints the code above. Which instruction is the last one before `ret`?"
options:
  - "`imul %rdi, %rax`"
  - text: "`add %rdi, %rax`"
    correct: true
    why: "The addition is the root of the tree, so it runs after both of its operands, including the multiplication."
  - "`mov $1, %rax`"
  - "`pop %rdi`"
explain: "The root of the tree is evaluated last. Its operands, including the whole multiplication, are computed before the root's own instruction."
```

```quiz
id: expr-operand-order
question: "Why does `gen_expr` evaluate the right operand first and the left one second?"
options:
  - "Because C evaluates the right operand of every operator first"
  - text: "So that after the pop the left operand is in %rax and the right in %rdi, ready for `sub %rdi, %rax`"
    correct: true
    why: "The second value computed stays in rax, so the left one is computed second to land there, and the right one is parked on the stack and popped into rdi."
  - "Because `push` can only save `%rax`, never `%rdi`"
  - "To make the generated code shorter"
explain: "The operand computed last is the one left in rax. Computing the right one first puts the left one there, which is the register `sub`, `idiv` and `cmp` treat as the left side."
```

```quiz
id: expr-trace-compare
question: "What does `int main() { return 3 <= 2; }` exit with when compiled by this compiler?"
options:
  - "3"
  - "2"
  - text: "0"
    correct: true
    why: "3 <= 2 is false, so `setle` writes 0 into %al and `movzbl` clears the rest."
  - "1"
explain: "A comparison in C is an int that is 1 when true and 0 when false. 3 is not less than or equal to 2, so the exit status is 0."
```

## Write the parser levels

```task
id: precedence
title: Parse the binary operators with the right precedence
goal: |
  In `~/lab/project-compiler/cc`, the code generator already knows every binary operator, but
  `expr.c` is a stub: `equality()` returns a single operand, so `1 + 2` stops the parser at the
  `+`. Write the four levels in `expr.c`:

  - `mul` handles `*` and `/` over `unary()`;
  - `add` handles `+` and `-` over `mul`, using `new_add` and `new_sub`;
  - `relational` handles `<`, `<=`, `>` and `>=` over `add`;
  - `equality` handles `==` and `!=` over `relational`.

  Every level is a loop, so operators of one level group from the left. `a > b` is built as
  `b < a` and `a >= b` as `b <= a`, because the generator only knows less-than. Build nodes with
  `new_binary(kind, lhs, rhs)`; `consume("+")` returns 1 and moves on if the next token is `+`.
  Run `sh cc-run.sh tests/s2-prec.c` to see the result.
hints:
  - "A level is `n = next_level(); while (more) { if (consume(\"+\")) n = new_add(n, next_level()); else if ... else more = 0; }`."
  - "Define `mul` first, then `add`, `relational` and `equality`, so each is defined before it is called."
  - "`a > b` is `new_binary(ND_LT, add(), n)` after you have already parsed `a` into `n`: the new right operand becomes the left child."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/expressions.sh
  prepare_expressions expr.c
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Multiplication binds tighter than addition
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s2-prec.c
    expect: exit=7
  - name: Subtraction groups from the left
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s2-leftassoc.c
    expect: exit=5
  - name: Parentheses and comparison chains parse
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s2-paren.c && sh cc-run.sh tests/s2-cmpchain.c && sh cc-run.sh tests/s2-mix.c
    expect: "exit=9\nexit=1\nexit=1"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > expr.c <<'C'
  #include "cc.h"

  struct Node *mul(void) {
      struct Node *n = unary();
      int more = 1;
      while (more) {
          if (consume("*"))
              n = new_binary(ND_MUL, n, unary());
          else if (consume("/"))
              n = new_binary(ND_DIV, n, unary());
          else
              more = 0;
      }
      return n;
  }

  struct Node *add(void) {
      struct Node *n = mul();
      int more = 1;
      while (more) {
          if (consume("+"))
              n = new_add(n, mul());
          else if (consume("-"))
              n = new_sub(n, mul());
          else
              more = 0;
      }
      return n;
  }

  struct Node *relational(void) {
      struct Node *n = add();
      int more = 1;
      while (more) {
          if (consume("<"))
              n = new_binary(ND_LT, n, add());
          else if (consume("<="))
              n = new_binary(ND_LE, n, add());
          else if (consume(">"))
              n = new_binary(ND_LT, add(), n);
          else if (consume(">="))
              n = new_binary(ND_LE, add(), n);
          else
              more = 0;
      }
      return n;
  }

  struct Node *equality(void) {
      struct Node *n = relational();
      int more = 1;
      while (more) {
          if (consume("=="))
              n = new_binary(ND_EQ, n, relational());
          else if (consume("!="))
              n = new_binary(ND_NE, n, relational());
          else
              more = 0;
      }
      return n;
  }
  C
  cy-build .
  sh cc-run.sh tests/s2-prec.c
```

```task
id: binary-ops
title: Emit the machine instructions for the operators
goal: |
  Now the other half. In `~/lab/project-compiler/cc` the parser is complete and `gen_binop` in
  `binop.c` is a stub that emits nothing, so every expression computes garbage. The left operand
  is in `%rax` and the right in `%rdi`; leave the result in `%rax`:

  - `+`, `-` and `*` with `add`, `sub` and `imul`;
  - `/` with `cqo` and `idiv %rdi`;
  - `==`, `!=`, `<` and `<=` with `cmp %rdi, %rax`, then `sete`, `setne`, `setl` or `setle` into
    `%al`, then `movzbl %al, %eax` so the whole register holds 0 or 1.

  `n->kind` is one of `ND_ADD`, `ND_SUB`, `ND_MUL`, `ND_DIV`, `ND_EQ`, `ND_NE`, `ND_LT` and
  `ND_LE`. Use `error("unknown binary operator")` for anything else.
hints:
  - "In a `printf` format write `%%rax` and `%%rdi`, and end each instruction with `\\n`."
  - "Compare first, then pick the `set` instruction by kind, and the comparisons share their `cmp` and `movzbl`."
  - "`-6 / 2` needs the sign extension: `cqo` goes right before `idiv %rdi`."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/expressions.sh
  prepare_expressions binop.c
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Division truncates toward zero, including negatives
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s2-div.c && sh cc-run.sh tests/s2-negdiv.c && sh cc-run.sh tests/s2-divdiv.c
    expect: "exit=3\nexit=253\nexit=1"
  - name: Comparisons produce 0 or 1
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && for t in lt le eq ne gt ge; do sh cc-run.sh tests/s2-$t.c; done
    expect: "exit=1\nexit=0\nexit=1\nexit=0\nexit=1\nexit=0"
  - name: Subtraction takes left minus right
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s2-leftassoc.c && sh cc-run.sh tests/s2-neg.c
    expect: "exit=5\nexit=2"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > binop.c <<'C'
  #include "cc.h"

  void gen_binop(struct Node *n) {
      if (n->kind == ND_ADD) {
          printf("  add %%rdi, %%rax\n");
      } else if (n->kind == ND_SUB) {
          printf("  sub %%rdi, %%rax\n");
      } else if (n->kind == ND_MUL) {
          printf("  imul %%rdi, %%rax\n");
      } else if (n->kind == ND_DIV) {
          printf("  cqo\n");
          printf("  idiv %%rdi\n");
      } else if (n->kind == ND_EQ || n->kind == ND_NE || n->kind == ND_LT || n->kind == ND_LE) {
          printf("  cmp %%rdi, %%rax\n");
          if (n->kind == ND_EQ)
              printf("  sete %%al\n");
          else if (n->kind == ND_NE)
              printf("  setne %%al\n");
          else if (n->kind == ND_LT)
              printf("  setl %%al\n");
          else
              printf("  setle %%al\n");
          printf("  movzbl %%al, %%eax\n");
      } else {
          error("unknown binary operator");
      }
  }
  C
  cy-build .
  sh cc-run.sh tests/s2-prec.c
```

## When it goes wrong

````mistakes
Associativity from the wrong recursion. If the additive level calls itself for its right
operand instead of looping, the tree leans the other way and `10 - 2 - 3` becomes
`10 - (2 - 3)`. Change `new_sub(n, mul())` into `new_sub(n, add())` in `expr.c` and the
compiler builds without a complaint:

```console
$ cd bad && gcc -std=c23 *.c -o prog && ./prog ../tests/s2-leftassoc.c > ../la.s && cd .. && x86_64-linux-gnu-gcc la.s -o la && cy-x86 ./la; echo $?
11
```

It exits 11, not 5. Nothing crashes and no message appears: a precedence bug is a wrong answer.
This is why the compiler has a test file with the expected status in its first line, and why
the ninth lesson turns those files into a suite.

Forgetting `cqo` before `idiv`. The program assembles and links, then dies when it runs:

```console
$ ./prog tests/s2-div.c | grep -v cqo > nocqo.s && x86_64-linux-gnu-gcc nocqo.s -o nocqo && cy-x86 ./nocqo; echo $?
Floating point exception (core dumped)
136
```

`Floating point exception` is the shell's name for `SIGFPE`, and `136` is the exit status it
reports for a process killed by signal 8. The signal is named for floating point but the
processor raises it for any divide error, and a stale `rdx` makes the 128-bit dividend too big.
````
