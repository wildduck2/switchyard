---
id: evaluation-order
title: Evaluation order and sequencing
summary: Precedence says how an expression groups, not when its parts run. Two writes to the same object with no sequencing between them is undefined behavior, and the order function arguments run in is not even fixed.
minutes: 15
objectives:
  - Separate operator grouping (precedence) from the order side effects actually happen
  - Spot an unsequenced read and write of one object that makes an expression undefined
  - Know that argument and operand evaluation order is unspecified, and not rely on it
sources:
  - title: "Modern C, 3rd edition: Sequencing and side effects"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "Order of evaluation"
    url: https://en.cppreference.com/w/c/language/eval_order
  - title: "N3220 (C23 working draft)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "C expressions"
    url: https://en.cppreference.com/w/c/language/expressions
    kind: reference
    note: How C defines expressions, value computation and side effects, and where sequencing fits.
---

The last lesson was about how an expression *groups*. This one is about *when* its
parts run, which is a different question with a surprising answer. Precedence tells
you that `a + b * c` multiplies before it adds. It does **not** tell you whether `a`
or `b` is computed first, and for most operators C deliberately leaves that order
unspecified so the compiler can pick the fastest one. Usually that freedom is
invisible. It stops being invisible the moment two parts of one expression touch the
same object, and then the rules decide whether your program even has a defined
meaning.

## Sequencing, not ordering

C defines evaluation with **sequence points** and the "sequenced-before" relation: a
rule for which side effects (writes to memory, `printf` output) are guaranteed to
finish before which others. A few operators impose an order on their operands:
`&&`, `||`, the comma operator, and `?:` all finish their left side before their
right. Almost everything else, including `+`, `*`, and the arguments of a function
call, does not. Two computations with no sequencing between them are **unsequenced**,
and the compiler may run them in either order or interleave them.

The dangerous rule follows from that. If an object is written and then also read or
written again, with no sequence point between the two, the behavior is **undefined**.
Not "the order is unpredictable", undefined: the standard places no requirement on
what the program does at all.

```c
#include <stdio.h>

int main(void) {
    int i = 1;
    int x = i++ + i++;      // two writes to i, unsequenced: undefined
    printf("x=%d i=%d\n", x, i);
    return 0;
}
```

`i++ + i++` reads and writes `i` twice with nothing sequencing the two `++`. Both
compilers warn, in their own words:

```console
$ gcc -std=c23 -Wall -Wextra seq.c -o seq
seq.c: In function 'main':
seq.c:4:20: warning: operation on 'i' may be undefined [-Wsequence-point]
    4 |     int x = i++ + i++;      // two writes to i, unsequenced: undefined
      |                   ~^~
$ ./seq
x=3 i=3
```

```console
$ clang -std=c23 -Wall -Wextra seq.c -o seq
seq.c:4:14: warning: multiple unsequenced modifications to 'i' [-Wunsequenced]
    4 |     int x = i++ + i++;      // two writes to i, unsequenced: undefined
      |              ^     ~~
```

GCC calls it `-Wsequence-point`, Clang `-Wunsequenced`; both point at the same `i`.
The `x=3` this build printed is not *the* answer, it is *an* answer. A different
compiler, or the same one at a different optimization level, may print something
else or nothing meaningful, and none of them is wrong, because the program never had
a defined result. The fix is never to parenthesize, parentheses change grouping, not
sequencing. The fix is to write the two steps as two statements, or to not modify `i`
twice: `int x = 2 * i + 1; i += 2;`.

```warning Parentheses do not add sequencing
`(i++) + (i++)` is exactly as undefined as `i++ + i++`. Parentheses only group. The
only things that sequence are statement boundaries (`;`), the four short-circuiting
and comma operators, and a function call's body relative to its caller.
```

## Argument order is unspecified

A function call evaluates its arguments before the call, but *in no particular order*.
When the arguments have side effects, the order shows. Here `next` hands out the next
integer each time it is called, and the three calls are arguments to one `printf`:

```c
#include <stdio.h>

static int next(void) { static int n = 0; return ++n; }

int main(void) {
    printf("%d %d %d\n", next(), next(), next());
    return 0;
}
```

The same source, compiled by the two compilers, prints different lines:

```console
$ gcc -std=c23 -Wall -Wextra arg.c -o arg && ./arg
3 2 1
$ clang -std=c23 -Wall -Wextra arg.c -o arg && ./arg
1 2 3
```

GCC evaluated the arguments right to left, Clang left to right. Neither is a bug:
the standard leaves argument order **unspecified**, so each compiler picks one.
Unlike the `i++ + i++` case this is not undefined (each `next()` call is sequenced
within itself), but it is *unspecified*, and code that depends on which number lands
where is not portable. When call order matters, call in separate statements and keep
the results in variables.

```quiz
id: is-it-undefined
question: "Which of these is undefined behavior?"
options:
  - text: "`int x = i++ + i++;`"
    correct: true
    why: "`i` is modified twice with no sequence point between the modifications: undefined."
  - text: "`int x = i++ + 1;`"
    why: "`i` is modified once and read once as part of that same `i++`; there is no second unsequenced access."
  - text: "`f(i++, j++);`"
    why: "Two different objects are modified. The call order is unspecified, but each is modified only once, so it is defined."
  - text: "`int x = (i++, i++);`"
    why: "The comma operator sequences its left side before its right, so the two `++` are sequenced: defined (though odd)."
explain: "Undefined behavior needs two unsequenced accesses to the *same* object where at least one is a write. Only `i++ + i++` has that; `+` does not sequence its operands."
```

```quiz
id: arg-order-print
question: "`static int n = 0;` with `next()` returning `++n`. A program prints `printf(\"%d %d\\n\", next(), next());`. What can it print?"
options:
  - text: "`1 2` on one compiler and `2 1` on another"
    correct: true
    why: Argument order is unspecified, so either order is a legal result and compilers differ.
  - text: "Always `1 2`"
    why: Left-to-right is not guaranteed; GCC here evaluates arguments right to left.
  - text: "Always `2 1`"
    why: Right-to-left is not guaranteed either; Clang evaluates these left to right.
  - text: "It is undefined behavior"
    why: Each `next()` is sequenced within itself, so this is unspecified (a legal order is chosen), not undefined.
explain: "Argument evaluation order is unspecified. Each call is internally sequenced, so the behavior is defined, but which argument runs first is the compiler's choice: `1 2` or `2 1`."
```

## Make an undefined expression defined

Counting a value twice should be plain arithmetic, `x + x`, not two increments racing
in one expression. The starter below writes the doubling as `x++ + x++`, which looks
like it adds `x` to itself but is undefined: the build warns, and the value it
computes is not `2 * x`.

```task
id: fix-unsequenced
title: Rewrite the undefined doubling
goal: |
  In `~/lab/expressions-control-and-functions/twice`, `twice(x)` is meant to return
  `x + x`, the value counted twice. The starter writes it as `x++ + x++`, which is
  undefined, warns, and does not even give `2 * x`. Rewrite `twice` in `twice.c` so
  the build is clean under `-Wall -Wextra` and the result is `x + x`.
hints:
  - "Parentheses will not help; the problem is two writes to `x`, not grouping."
  - "`twice(x)` is `x + x` (or `2 * x`). Say that directly, with no `++`."
folder: /home/learner/lab/expressions-control-and-functions/twice
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/twice
  cd /home/learner/lab/expressions-control-and-functions/twice
  [ -f twice.h ] || cat > twice.h <<'H'
  int twice(int x);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "twice.h"
  int main(void) { printf("%d\n", twice(10)); return 0; }
  M
  [ -f twice.c ] || cat > twice.c <<'C'
  #include "twice.h"
  int twice(int x) {
      return x++ + x++;   /* undefined: two unsequenced writes to x */
  }
  C
checks:
  - name: the build is clean, with no sequence-point warning
    run: cy-build /home/learner/lab/expressions-control-and-functions/twice
    expect: ok
  - name: twice returns x + x
    run: |
      cy-test /home/learner/lab/expressions-control-and-functions/twice <<'T'
      #include <cy/assert.h>
      #include "twice.h"
      CY_TEST(doubles) {
          CY_ASSERT_EQ(twice(10), 20);
          CY_ASSERT_EQ(twice(7), 14);
          CY_ASSERT_EQ(twice(0), 0);
          CY_ASSERT_EQ(twice(-1), -2);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/twice
  cat > twice.c <<'C'
  #include "twice.h"
  int twice(int x) {
      return x + x;
  }
  C
  cy-build .
```

````mistakes
The bug hides inside array-style or counter-advancing code even without arrays. A
"read this slot and advance" written as one expression is the same trap:

```console
$ cat adv.c
#include <stdio.h>
int main(void) {
    int pos = 0;
    int pair = pos++ + pos;   // reads pos again after writing it, unsequenced
    printf("%d\n", pair);
    return 0;
}
$ gcc -std=c23 -Wall -Wextra adv.c -o adv
adv.c: In function 'main':
adv.c:4:19: warning: operation on 'pos' may be undefined [-Wsequence-point]
    4 |     int pair = pos++ + pos;   // reads pos again after writing it, unsequenced
      |                ~~~^~
```

`pos++ + pos` writes `pos` (the `++`) and reads `pos` again on the right, with no
sequencing between them: undefined, even though only one `++` appears. Advance on its
own line: `int pair = pos + pos; pos++;` if that is what you meant.
````
