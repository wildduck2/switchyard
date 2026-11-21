---
id: macros
title: Object and function macros
summary: Define object-like and function-like macros, see that the preprocessor only substitutes text, and parenthesize so the text still means what you wanted.
minutes: 16
objectives:
  - Define object-like and function-like macros and read their expansion with gcc -E
  - Parenthesize a macro's parameters and its whole body to survive the surrounding expression
  - Spot the double-evaluation trap when a macro argument has a side effect
sources:
  - title: "cppreference: Replacing text macros"
    url: https://en.cppreference.com/w/c/preprocessor/replace
  - title: "Modern C, 3rd edition: The preprocessor"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "N3220 (C23 working draft): 6.10.4 Macro replacement"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "GCC: Macros (The C Preprocessor)"
    url: https://gcc.gnu.org/onlinedocs/cpp/Macros.html
    kind: docs
    note: The reference for object-like and function-like macros, with the pitfalls spelled out.
---

You met a macro in the first module, where `#define LINES 3` made every later `LINES`
turn into `3` before the compiler proper ran. That is the whole preprocessor in one idea.
It runs before the compiler, it knows nothing about C's types, scopes or expressions, and
it does one thing well, replacing a name with the text you gave it. A *macro* is such a
name together with its replacement text. Its power and every one of its sharp edges come
from the same fact, that it is text substitution, not evaluation.

## Object-like macros: a name for a constant

An *object-like macro* takes no arguments. You write `#define NAME replacement`, and
every later `NAME` that stands as its own token becomes `replacement`. Here two of them
configure a retry loop in `macros_obj.c`:

```c
#include <stdio.h>

#define MAX_RETRIES 3
#define BACKOFF_MS  (MAX_RETRIES * 100)

int main(void) {
    for (int attempt = 1; attempt <= MAX_RETRIES; attempt++) {
        printf("attempt %d of %d, wait %d ms\n", attempt, MAX_RETRIES, BACKOFF_MS);
    }
    return 0;
}
```

Run only the preprocessor with `-E`, as in the four stages lesson, and look at the
tail, which is your own code with the macros already gone:

```console
$ gcc -E macros_obj.c | tail -n 9


# 6 "macros_obj.c"
int main(void) {
    for (int attempt = 1; attempt <= 3; attempt++) {
        printf("attempt %d of %d, wait %d ms\n", attempt, 3, (3 * 100));
    }
    return 0;
}
```

Every `MAX_RETRIES` is now `3`, and `BACKOFF_MS` became `(3 * 100)`. One macro expanded
inside another, because the preprocessor rescans the replacement text and expands any
macro names it finds there too. The compiler never sees `MAX_RETRIES` or `BACKOFF_MS`,
only `3` and `(3 * 100)`, and it works out the product while compiling. Built and run:

```console
$ gcc -std=c23 -Wall -Wextra macros_obj.c -o prog
$ ./prog
attempt 1 of 3, wait 300 ms
attempt 2 of 3, wait 300 ms
attempt 3 of 3, wait 300 ms
```

Notice the parentheses around `BACKOFF_MS`'s body. They are not decoration, and the
next section is about why.

## Function-like macros and the parenthesis rule

A *function-like macro* takes arguments. It is a name, then `(` with no space before
it, then parameters. The preprocessor substitutes the argument text wherever the
parameter appears. It looks like a function call, but nothing is called, and the
argument's text is pasted in as written.

That pasting is where the trap is. This `unparen.c` has a macro meant to square a value,
written the way you would write the expression by hand:

```c
#include <stdio.h>

#define SCALE(x) x * x

int main(void) {
    int side = 2 + 3;
    printf("SCALE(side)  = %d\n", SCALE(side));
    printf("SCALE(2 + 3) = %d\n", SCALE(2 + 3));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra unparen.c -o prog
$ ./prog
SCALE(side)  = 25
SCALE(2 + 3) = 11
```

`SCALE(side)` gave 25, but `SCALE(2 + 3)` gave 11, not 25. The preprocessor shows you
exactly why:

```console
$ gcc -E unparen.c | tail -n 6
int main(void) {
    int side = 2 + 3;
    printf("SCALE(side)  = %d\n", side * side);
    printf("SCALE(2 + 3) = %d\n", 2 + 3 * 2 + 3);
    return 0;
}
```

The argument `2 + 3` was pasted as the raw text `2 + 3`, so `x * x` became
`2 + 3 * 2 + 3`. C's precedence binds the `*` first, giving `2 + (3 * 2) + 3`, which is
11. The macro had no idea `2 + 3` was meant to be one value, because it only ever moved
text. The fix is to parenthesize every use of a parameter, and the whole body as well, as
in `fixed.c`:

```c
#include <stdio.h>

#define SCALE(x) ((x) * (x))

int main(void) {
    printf("SCALE(2 + 3) = %d\n", SCALE(2 + 3));
    return 0;
}
```

```console
$ gcc -E fixed.c | tail -n 4
int main(void) {
    printf("SCALE(2 + 3) = %d\n", ((2 + 3) * (2 + 3)));
    return 0;
}
$ gcc -std=c23 -Wall -Wextra fixed.c -o prog
$ ./prog
SCALE(2 + 3) = 25
```

The inner parentheses keep each argument together against operators inside the body, and
the outer pair keeps the whole result together against operators outside it, so
`100 / SCALE(2)` divides by the square and not only by the first factor. Parenthesize
both, always, in every function-like macro that expands to an expression.

```quiz
id: trace-unparenthesized
question: "With `#define ADD(a, b) a + b`, what does `4 * ADD(1, 2)` evaluate to?"
options:
  - text: "6, because the text becomes `4 * 1 + 2`, which is `(4 * 1) + 2`."
    correct: true
    why: "The macro pastes text, so `4 * ADD(1, 2)` is `4 * 1 + 2`, which is 6, not `4 * 3`."
  - text: "12, because the macro computes `1 + 2` first and then multiplies."
    why: "A macro does not compute. It substitutes text, and the `*` then binds before the `+`."
  - text: "3, because the `4 *` is dropped during substitution."
    why: "Nothing is dropped, and the full text `4 * 1 + 2` is what the compiler sees."
  - text: "It fails to compile."
    why: "It compiles fine. It only means something other than what you intended, without parentheses."
explain: "`ADD` expands to `a + b` with no parentheses, so `4 * ADD(1, 2)` is the text `4 * 1 + 2`, which is 6. Writing the body as `((a) + (b))` gives 12."
```

## The double-evaluation trap

Parentheses fix precedence, but a function-like macro has a second hazard that no
parentheses can reach. An argument that appears twice in the body is pasted twice, and
so its text runs twice. If that text has a side effect, the side effect happens twice.
This `dbleval.c` uses the textbook `MAX`, fully parenthesized, on an array index that
post-increments:

```c
#include <stdio.h>

#define MAX(a, b) ((a) > (b) ? (a) : (b))

int main(void) {
    int depth[] = {30, 7, 99};
    int i = 0;
    int biggest = MAX(depth[i++], 25);
    printf("biggest = %d, i = %d\n", biggest, i);
    return 0;
}
```

You asked for the larger of `depth[0]`, which is 30, and 25, expecting 30. Instead:

```console
$ gcc -std=c23 -Wall -Wextra dbleval.c -o prog
$ ./prog
biggest = 7, i = 2
```

`biggest` is 7 and `i` jumped to 2. The expansion tells the story:

```console
$ gcc -E dbleval.c | tail -n 6
    int depth[] = {30, 7, 99};
    int i = 0;
    int biggest = ((depth[i++]) > (25) ? (depth[i++]) : (25));
    printf("biggest = %d, i = %d\n", biggest, i);
    return 0;
}
```

`depth[i++]` appears twice. The condition reads `depth[0]`, 30, and increments `i` to 1.
30 > 25 is true, so the `?` branch reads `depth[i++]` again, now `depth[1]`, 7, and
increments `i` to 2. The result is a different element from the one you thought you
passed. A real function evaluates each argument once, but a macro evaluates again any
argument it names more than once. Keep arguments with side effects, such as `i++`, a call
that logs or a `read`, out of function-like macros, or write a real function instead,
which is the right tool whenever the body uses an argument more than once.

```quiz
id: double-eval-count
question: "With `#define MAX(a, b) ((a) > (b) ? (a) : (b))`, `int v[] = {8, 2, 5}; int k = 0; int r = MAX(v[k++], 3);`. What are `r` and `k` afterward?"
options:
  - text: "`r` is 2 and `k` is 2, because `v[k++]` is pasted into both the condition and the chosen branch."
    correct: true
    why: "The condition reads `v[0]`, 8, and k becomes 1. 8 > 3, so the branch reads `v[k++]` again, `v[1]`, 2, and k becomes 2."
  - text: "`r` is 8 and `k` is 1, because the argument runs once."
    why: "`v[k++]` appears twice in the expansion, so it is read twice and `k` advances twice."
  - text: "`r` is 8 and `k` is 2."
    why: "The returned value is the second read, `v[1]`, which is 2, not the first. Only `k` reaches 2."
  - text: "It is undefined behaviour."
    why: "The `?:` sequences its operands, so each read is well defined. The bug is that there are two reads, not one."
explain: "`MAX(v[k++], 3)` expands to `((v[k++]) > (3) ? (v[k++]) : (3))`. The condition reads `v[0]`, 8, and makes `k` 1. Since 8 > 3, the branch reads `v[k++]` a second time, `v[1]`, 2, making `k` 2. You get the wrong element, because the argument was evaluated twice."
```

## Write and test a hygienic macro

```task
id: wrap-index
title: A correctly parenthesized ring-buffer index
goal: |
  A ring buffer of `RING` slots maps any sequence number to a slot with a modulo. In
  `~/lab/the-preprocessor/ring`, finish the header `ring.h` so the object-like macro
  `RING` is `8` and the function-like macro `WRAP(i)` reduces `i` modulo `RING`. The
  starter leaves `WRAP` unparenthesized, so it breaks when the argument is a sum or when
  the result sits inside a larger expression. Parenthesize it so both tests pass.
hints:
  - "`WRAP(i)` should expand to `((i) % RING)`, with the argument in its own parentheses and the whole body in another pair."
  - "`WRAP(6 + 4)` must be `((6 + 4) % 8)`, which is 2, not `6 + 4 % 8`, which is 10."
  - "`16 / WRAP(10)` must divide by the wrapped value, so the body needs its outer parentheses too."
folder: /home/learner/lab/the-preprocessor/ring
setup: |
  mkdir -p /home/learner/lab/the-preprocessor/ring
  cd /home/learner/lab/the-preprocessor/ring
  [ -f ring.h ] || cat > ring.h <<'H'
  #define RING 8
  #define WRAP(i) i % RING
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "ring.h"
  int main(void) {
      printf("%d\n", WRAP(6 + 4));
      return 0;
  }
  M
checks:
  - name: WRAP survives an additive argument and a surrounding divide
    run: |
      cy-test /home/learner/lab/the-preprocessor/ring <<'T'
      #include <cy/assert.h>
      #include "ring.h"
      CY_TEST(wrap) {
          CY_ASSERT_EQ(WRAP(6 + 4), 2);
          CY_ASSERT_EQ(16 / WRAP(10), 8);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-preprocessor/ring
  cat > ring.h <<'H'
  #define RING 8
  #define WRAP(i) ((i) % RING)
  H
  cy-build .
```

````mistakes
Call a function-like macro with the wrong number of arguments, and you learn that the
preprocessor counts them. Here is `argcount.c`:

```c
#include <stdio.h>

#define AREA(w, h) ((w) * (h))

int main(void) {
    printf("%d\n", AREA(5));
    return 0;
}
```

GCC says so and then, because the name never expanded, the compiler reports it as an
unknown identifier:

```console
$ gcc -std=c23 -Wall -Wextra argcount.c -o prog
argcount.c: In function 'main':
argcount.c:6:26: error: macro 'AREA' requires 2 arguments, but only 1 given
    6 |     printf("%d\n", AREA(5));
      |                          ^
argcount.c:3:9: note: macro 'AREA' defined here
    3 | #define AREA(w, h) ((w) * (h))
      |         ^~~~
argcount.c:6:20: error: 'AREA' undeclared (first use in this function)
    6 |     printf("%d\n", AREA(5));
      |                    ^~~~
argcount.c:6:20: note: each undeclared identifier is reported only once for each function it appears in
```

Clang words the count differently and points at the definition the same way:

```console
$ clang -std=c23 -Wall -Wextra argcount.c -o prog
argcount.c:6:26: error: too few arguments provided to function-like macro invocation
    6 |     printf("%d\n", AREA(5));
      |                          ^
argcount.c:3:9: note: macro 'AREA' defined here
    3 | #define AREA(w, h) ((w) * (h))
      |         ^
argcount.c:6:20: error: use of undeclared identifier 'AREA'
    6 |     printf("%d\n", AREA(5));
      |                    ^~~~
2 errors generated.
```

Both point at the invocation and at the `#define`. The second error in each shows that
this is a macro problem. Because the preprocessor refused to expand `AREA`, the compiler
met a bare name it had never heard of. When an undeclared identifier error names
something you wrote as a macro, check the argument count first.
````
