---
id: control-flow
title: Control flow
summary: "C's branches and loops hold no surprises for you, but three of their details do: a switch falls through its cases unless you stop it, the short-circuit operators choose whether to run their right side, and C23 has an attribute that marks a deliberate fall-through."
minutes: 16
objectives:
  - Branch with if/else and with switch, stopping or marking each case's fall-through
  - Choose among while, for and do while by when the test runs
  - Use && and || for their short-circuit, running the right side only when it matters
sources:
  - title: "Modern C, 3rd edition: Control flow"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "switch statement"
    url: https://en.cppreference.com/w/c/language/switch
  - title: "GCC warning options: -Wimplicit-fallthrough"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "if statement and the attribute specifiers"
    url: https://en.cppreference.com/w/c/language/if
    kind: reference
    note: The branch statements and where the C23 attribute tokens like `[[fallthrough]]` may appear.
---

You already know `if`, `switch` and three kinds of loop from other languages, so this
lesson does not teach them from scratch. It teaches three places where C's versions
behave differently from what you might expect, and each has broken working code. A
`switch` case runs into the next unless you stop it, the logical operators decide
whether to evaluate their right operand at all, and C23 adds an attribute to say that
you meant a case to fall through.

## switch falls through

A `switch` jumps to the matching `case` label and then keeps executing, straight
through any later `case` labels, until it reaches a `break` or the closing brace. The
labels are entry points, not separate blocks. That is occasionally what you want and
usually a bug. Here it is wanted, in a function that classifies a byte from a token
stream, where several bytes share an answer:

```c
#include <stdio.h>

// classify one byte: 0 space, 1 digit, 2 other
static int kind(int c) {
    switch (c) {
        case ' ':
        case '\t':
            return 0;
        case '0' ... '9':      // a GCC/Clang range label
            return 1;
        default:
            return 2;
    }
}

int main(void) {
    printf("%d %d %d\n", kind(' '), kind('7'), kind('x'));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sw.c -o sw && ./sw
0 1 2
```

`case ' ':` has no body and falls straight into `case '\t':`, so both space and tab
reach `return 0`. The `return` leaves the function, which is why no `break` is needed
here. The `case '0' ... '9':` range is a GCC and Clang extension that suits byte
classification. Standard C would need ten labels.

Now the bug. Leave out the stops between cases that do have bodies, and each one runs
into the next:

```c
static int score(int grade) {
    int bonus = 0;
    switch (grade) {
        case 3:
            bonus += 10;
        case 2:
            bonus += 10;
        case 1:
            bonus += 10;
    }
    return bonus;
}
```

With `grade` 3 this adds 10 three times and returns 30, because case 3 falls into 2
and 1. Sometimes that cumulative effect is intended, but usually a `break` is missing.
GCC warns about it under `-Wextra`, which turns on `-Wimplicit-fallthrough`. Clang
warns only when you add `-Wimplicit-fallthrough` yourself, so the command names the
flag:

```console
$ gcc -std=c23 -Wall -Wextra -Wimplicit-fallthrough ft.c -o ft
ft.c: In function 'score':
ft.c:6:19: warning: this statement may fall through [-Wimplicit-fallthrough=]
    6 |             bonus += 10;
      |             ~~~~~~^~~~~
ft.c:7:9: note: here
    7 |         case 2:
      |         ^~~~
ft.c:8:19: warning: this statement may fall through [-Wimplicit-fallthrough=]
    8 |             bonus += 10;
      |             ~~~~~~^~~~~
ft.c:9:9: note: here
    9 |         case 1:
      |         ^~~~
```

When you do want the fall-through, C23 gives you a way to say so that also silences
the warning. It is the `[[fallthrough]]` attribute, written as a statement just before
the next label:

```c
static int score(int grade) {
    int bonus = 0;
    switch (grade) {
        case 3:
            bonus += 10;
            [[fallthrough]];
        case 2:
            bonus += 10;
            [[fallthrough]];
        case 1:
            bonus += 10;
    }
    return bonus;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -Wimplicit-fallthrough ft2.c -o ft2 && ./ft2
10 20 30
```

`score(1)` is 10, `score(2)` is 20 and `score(3)` is 30, each grade's bonus plus every
lower grade's. The attribute compiles to nothing. It only marks intent, so that a
reader, and the warning, can tell a deliberate fall-through from a forgotten `break`.

## The three loops differ in when they test

`while`, `for` and `do`/`while` are the same loop with the test in different places.
`while` tests before each pass, so the body may run zero times. `for` is a `while`
with the setup, the test and the step gathered onto one line. `do`/`while` tests after
the body, so the body always runs at least once.

```c
#include <stdio.h>
int main(void) {
    unsigned v = 0b10110100u;
    int bits = 0;
    for (unsigned m = v; m != 0; m >>= 1)   // walk the bits, low to high
        bits += m & 1u;
    printf("set bits: %d\n", bits);

    int n = 40;
    int steps = 0;
    while (n > 0) { n /= 2; steps++; }       // test first
    printf("halvings: %d\n", steps);

    int tries = 0;
    do { tries++; } while (tries < 3);        // body runs, then tests
    printf("tries: %d\n", tries);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra loops.c -o loops && ./loops
set bits: 4
halvings: 6
tries: 3
```

Use `do`/`while` only when the body must run before you can test, such as reading one
item before you know whether more follow. Most loops read more naturally as `for` or
`while`. `break` leaves the nearest loop and `continue` skips to its next pass, as in
other languages.

## && and || choose whether to run the right side

The logical operators *short-circuit*. `a && b` evaluates `b` only if `a` was true,
and `a || b` evaluates `b` only if `a` was false. They also sequence the left side
before the right, the rule from the last lesson, so the choice is made before the
right side can run. That makes them control flow as well as arithmetic.

```c
#include <stdio.h>
static int noisy(int v, char tag) { printf("  check %c\n", tag); return v; }
int main(void) {
    printf("AND:\n");
    if (noisy(0, 'a') && noisy(1, 'b')) {}
    printf("OR:\n");
    if (noisy(1, 'c') || noisy(1, 'd')) {}
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sc.c -o sc && ./sc
AND:
  check a
OR:
  check c
```

`check b` and `check d` never print. In the `&&`, `a` was 0, which is false, so the
right side was skipped, because the whole expression is already false. In the `||`,
`c` was 1, which is true, so the right side was skipped, because the whole expression
is already true. You rely on this all the time, in tests such as "is this value valid,
and does it pass the next test", where the second test is safe to run only because
the first was true.

```quiz
id: fallthrough-trace
question: "With the cumulative `score` that uses `[[fallthrough]]` between every case, what does `score(2)` return?"
options:
  - text: "20"
    correct: true
    why: "case 2 adds 10 and falls through to case 1, which adds 10, giving 20. case 3 is never entered."
  - text: "10"
    why: The fall-through means case 2 continues into case 1, so two tens are added, not one.
  - text: "30"
    why: Entry is at case 2, not case 3, so only cases 2 and 1 run.
  - text: "0"
    why: "`grade` is 2, which matches case 2, so the switch does run."
explain: "A switch enters at the matching label and falls through the rest. `score(2)` enters at case 2, adding 10, falls into case 1, adding 10, and returns 20."
```

```quiz
id: short-circuit-count
question: "How many times does `f` run? `int g(void){return 0;} int f(void){ /* ... */ return 1; } ... if (g() && f() || f()) {}`"
options:
  - text: "Once"
    correct: true
    why: "`g()` is 0, so `g() && f()` skips the first `f()` and is false. Then `|| f()` must run the second `f()` once."
  - text: "Twice"
    why: The first `f()` is skipped because `g()` was false, so only the `||` side runs `f()`.
  - text: "Zero times"
    why: "`&&` is false, so `||` must evaluate its right operand, which calls `f()` once."
  - text: "Three times"
    why: Short-circuiting skips the first `f()`. There are only two `f()` calls in the source, and one runs.
explain: "`g()` is 0, so `&&` short-circuits past the first `f()` and yields false. `||` then evaluates the second `f()`, so `f` runs once."
```

## Build a classifier with switch

A lexer's first job is to put each byte into a class, which takes a `switch` with
shared cases and a `default`.

```task
id: classify-byte
title: Classify a byte
goal: |
  In `~/lab/expressions-control-and-functions/lex`, finish `classify(int c)` in
  `lex.c` so it returns 0 for a space or tab, 1 for a digit `'0'`..`'9'`, 2 for a
  lowercase letter `'a'`..`'z'`, and 3 for anything else. Use a single `switch`.
hints:
  - "Let `' '` and `'\\t'` share a `case` by stacking the labels with no body between them."
  - "A range label `case 'a' ... 'z':` covers the letters in one line."
  - "`return` from each case, and then no `break` is needed."
folder: /home/learner/lab/expressions-control-and-functions/lex
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/lex
  cd /home/learner/lab/expressions-control-and-functions/lex
  [ -f lex.h ] || cat > lex.h <<'H'
  int classify(int c);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "lex.h"
  int main(void) { printf("%d %d %d %d\n", classify(' '), classify('7'), classify('q'), classify('+')); return 0; }
  M
  [ -f lex.c ] || cat > lex.c <<'C'
  #include "lex.h"
  int classify(int c) {
      (void)c;
      return 3;   /* TODO: classify with a switch */
  }
  C
checks:
  - name: classify sorts bytes into four classes
    run: |
      cy-test /home/learner/lab/expressions-control-and-functions/lex <<'T'
      #include <cy/assert.h>
      #include "lex.h"
      CY_TEST(classes) {
          CY_ASSERT_EQ(classify(' '), 0);
          CY_ASSERT_EQ(classify('\t'), 0);
          CY_ASSERT_EQ(classify('0'), 1);
          CY_ASSERT_EQ(classify('9'), 1);
          CY_ASSERT_EQ(classify('a'), 2);
          CY_ASSERT_EQ(classify('z'), 2);
          CY_ASSERT_EQ(classify('+'), 3);
          CY_ASSERT_EQ(classify('A'), 3);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/lex
  cat > lex.c <<'C'
  #include "lex.h"
  int classify(int c) {
      switch (c) {
          case ' ':
          case '\t':
              return 0;
          case '0' ... '9':
              return 1;
          case 'a' ... 'z':
              return 2;
          default:
              return 3;
      }
  }
  C
  cy-build .
```

````mistakes
The forgotten `break` is the oldest `switch` bug there is. Here a dispatch on a
command byte, returning 0 for none, 1 for read and 2 for write, gives the wrong answer
because case `'r'` runs into case `'w'`:

```console
$ gcc -std=c23 -Wall -Wextra -Wimplicit-fallthrough cmd.c -o cmd
cmd.c: In function 'act':
cmd.c:6:21: warning: this statement may fall through [-Wimplicit-fallthrough=]
    6 |         case 'r': r = 1;
      |                   ~~^~~
cmd.c:7:9: note: here
    7 |         case 'w': r = 2;
      |         ^~~~
$ ./cmd
2
```

`act('r')` was meant to return 1, for read, but returns 2, for write. Case `'r'` set
`r` to 1 and then fell into case `'w'`, which overwrote it with 2. A `break` after each
case stops the fall-through. GCC warns about this kind of bug under `-Wextra`, and
Clang does once you add `-Wimplicit-fallthrough`.
````
