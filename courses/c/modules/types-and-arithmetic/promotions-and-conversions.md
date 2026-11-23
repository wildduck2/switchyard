---
id: promotions-and-conversions
title: Promotions and conversions
summary: Predict the integer promotions and the usual arithmetic conversions, the rules that decide which type an expression is computed in, including the conversion from signed to unsigned that breaks comparisons.
minutes: 18
objectives:
  - Apply the integer promotions that widen small types to int before arithmetic
  - Apply the usual arithmetic conversions that pick a common type for a binary operator
  - Recognize the signed-to-unsigned conversion that makes a comparison or subtraction go wrong
sources:
  - title: "cppreference: Implicit conversions"
    url: https://en.cppreference.com/w/c/language/conversion
  - title: "N3220 (C23 working draft): Arithmetic operands"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "Modern C, 3rd edition: Basic values and data"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cppreference: Arithmetic operators"
    url: https://en.cppreference.com/w/c/language/operator_arithmetic
    kind: reference
    note: States which conversions each arithmetic operator applies to its operands.
  - title: "GCC: Warning options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
    kind: docs
    note: What `-Wsign-compare` and `-Wconversion` look for.
---

An expression like `a + b` looks as if it only adds two numbers. In C it does more.
Before adding, the compiler may change the type of each operand, and the sum's type is
not always a type you wrote. These changes happen without any message, and the
standard specifies them exactly. Learn them and the output stops surprising you. Skip
them, and a comparison between a count and a limit can return the wrong answer.

## Integer promotions: small types become int

A value of a type narrower than `int`, such as a `char`, a `short`, a `bool` or a
bit-field, is converted to `int` before it takes part in arithmetic. (If `int` could
not hold all its values, it would become `unsigned int`, but on Linux every narrower
type fits.) This is the *integer promotion*. It means a `char` plus a `char` is
computed as `int` plus `int`, so intermediate sums do not overflow a byte:

```c
#include <stdio.h>

int main(void) {
    unsigned char a = 200, b = 100;
    int sum = a + b;                 /* both promote to int, no wrap */
    printf("200 + 100 computed as int = %d\n", sum);

    short s = -1;
    int widened = s;                 /* sign-extends */
    printf("short -1 widened to int = %d\n", widened);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra promote.c -o promote
$ ./promote
200 + 100 computed as int = 300
short -1 widened to int = -1
```

`200 + 100` is `300`, not a wrapped byte, because each `unsigned char` became an `int`
first. Promotion is why you almost never do arithmetic directly in `char` or `short`,
since the language lifts them to `int` for you. A signed type is sign-extended when it
widens, so a `short` holding `-1` stays `-1` as an `int` instead of turning into a
large positive value.

## The usual arithmetic conversions: picking a common type

When a binary operator has two operands of different types, and promotion has not
already made them equal, C converts them to one common type before operating. These
rules are the *usual arithmetic conversions*. In brief:

- If either operand is a floating type, the other becomes that floating type.
- Otherwise both are promoted, and the one of lower *rank* is converted to the higher
  rank. `long long` ranks above `long`, which ranks above `int`.
- At the same rank, if one is unsigned and the other signed, the result is unsigned.

That last rule causes the trouble. When a signed and an unsigned `int` meet, the signed
value is converted to unsigned, and a negative number becomes a large positive one:

```c
#include <stdio.h>

int main(void) {
    int packets = -1;
    unsigned budget = 1;
    printf("-1 < 1u ? %d\n", packets < budget);

    unsigned have = 1;
    unsigned want = 3;
    printf("1 - 3 in unsigned = %u\n", have - want);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra mix.c -o mix
mix.c: In function 'main':
mix.c:6:38: warning: comparison of integer expressions of different signedness: 'int' and 'unsigned int' [-Wsign-compare]
    6 |     printf("-1 < 1u ? %d\n", packets < budget);
      |                                      ^
$ ./mix
-1 < 1u ? 0
1 - 3 in unsigned = 4294967294
```

`packets < budget` looks true, since -1 is less than 1. But `packets`, a signed `int`,
is converted to `unsigned` for the comparison, and `-1` as an unsigned value is
`4294967295`, which is not less than `1`. So the comparison is false and prints `0`.
The second line shows the same arithmetic in a subtraction. Among unsigned values
`1 - 3` cannot be `-2`, so the result is `-2` modulo 2^32, which is `4294967294`.

The compiler warned about the comparison. `-Wsign-compare`, part of `-Wextra`, flags
this mix. Clang words it differently and underlines both operands:

```console
$ clang -std=c23 -Wall -Wextra mix.c -o mix
mix.c:6:38: warning: comparison of integers of different signs: 'int' and 'unsigned int' [-Wsign-compare]
    6 |     printf("-1 < 1u ? %d\n", packets < budget);
      |                              ~~~~~~~ ^ ~~~~~~
1 warning generated.
```

The cure is not to mix signedness at all. Keep counts and sizes in one family. If
`budget` is unsigned because it can never be negative, make `packets` unsigned too, or
compare in a signed type wide enough for both.

## Check yourself

```quiz
id: char-sum-type
question: "`char a = 100, b = 100;` and then `int big = a + b;`. What is `big`, and why no overflow?"
options:
  - text: "200, because each `char` is promoted to `int` before the addition."
    correct: true
    why: Integer promotion lifts both operands to `int`, where 200 fits easily.
  - text: "-56, because `100 + 100` overflows a signed `char`."
    why: The addition never happens in `char`. Promotion makes it an `int` addition.
  - text: "It is undefined behaviour."
    why: "Nothing overflows: the sum is computed in `int`, whose range covers 200."
  - text: "200, but only because `char` is unsigned on this machine."
    why: The sum is 200 whether `char` is signed or unsigned, because the addition happens in `int`.
explain: Small types promote to `int` before arithmetic, so `char + char` is an `int` addition.
```

```quiz
id: trace-sign-compare
question: "`int n = -1; unsigned u = 1; printf(\"%d\\n\", n < u);`. What prints?"
options:
  - text: "0"
    correct: true
    why: "`n` converts to unsigned (4294967295), which is not less than 1, so the comparison is false."
  - text: "1"
    why: It would be true only if the comparison stayed signed. The usual arithmetic conversions make it unsigned first.
  - text: "-1"
    why: A comparison yields 0 or 1, never -1.
  - text: "It is undefined behaviour."
    why: "It is well defined, just surprising: the signed operand becomes a large unsigned value."
explain: "At equal rank, signed meets unsigned as unsigned. `-1` becomes `UINT_MAX`, so `n < u` is false."
```

```quiz
id: common-type
question: Which operand is converted in `long total = some_int + some_long;` (with `some_int` an `int` and `some_long` a `long`)?
options:
  - text: The `int` is converted to `long`, the higher-ranked type.
    correct: true
    why: The usual arithmetic conversions raise the lower rank to the higher before adding.
  - text: The `long` is converted to `int`.
    why: Conversion goes up to the higher rank, so no range is lost.
  - text: Neither. They are added at their own types.
    why: A binary operator needs one common operand type, so the lower-ranked one is converted.
  - text: Both become `long long`.
    why: The common type is the higher of the two actual ranks, `long`, not a step beyond.
explain: Same-signedness operands convert to the higher rank, here `long`.
```

## Build it yourself

```task
id: fix-sign-compare
title: Make a budget check honest
goal: |
  `~/lab/types-and-arithmetic/budget/main.c` checks whether a count is under a limit,
  but it compares a signed `int` with an `unsigned`, so it builds with a warning. Make
  it build clean under `-Wall -Wextra`, so that `cy-build` prints `ok`, and still print
  `under limit: 1`. Keep both values in the same signedness.
hints:
  - "`-Wsign-compare` fires when one side of `<` is signed and the other unsigned."
  - "If a count can never be negative, declaring it `unsigned` removes the mismatch."
folder: /home/learner/lab/types-and-arithmetic/budget
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/budget
  [ -f /home/learner/lab/types-and-arithmetic/budget/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/budget/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int sent = 10;
      unsigned limit = 32u;
      printf("under limit: %d\n", sent < limit);
      return 0;
  }
  C
checks:
  - name: the build is clean under -Wall -Wextra
    run: cy-build /home/learner/lab/types-and-arithmetic/budget
    expect: ok
solution: |
  cd /home/learner/lab/types-and-arithmetic/budget
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      unsigned sent = 10;
      unsigned limit = 32u;
      printf("under limit: %d\n", sent < limit);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Here is the warning again, from `mix.c` above:

```console
$ gcc -std=c23 -Wall -Wextra mix.c -o mix
mix.c: In function 'main':
mix.c:6:38: warning: comparison of integer expressions of different signedness: 'int' and 'unsigned int' [-Wsign-compare]
    6 |     printf("-1 < 1u ? %d\n", packets < budget);
      |                                      ^
```

The warning is easy to wave away, and the program runs, so the mistake ships. The
value that triggers it is often a sentinel. A function returns a count as a signed
`int`, with `-1` for "unknown", and the caller compares it with an unsigned capacity.
The `-1` becomes `UINT_MAX`, the check passes when it should fail, and a buffer is
treated as huge. To make the compiler stop you, build with `-Werror=sign-compare`,
which turns this one warning into an error.
````
