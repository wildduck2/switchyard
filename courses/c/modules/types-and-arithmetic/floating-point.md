---
id: floating-point
title: Floating point
summary: Use float and double as the IEEE 754 binary types they are, and know where rounding error, failed equality, and the special values infinity and NaN come from.
minutes: 18
objectives:
  - Describe float and double as fixed-size IEEE 754 binary formats, not exact decimals
  - Explain why 0.1 + 0.2 is not 0.3 and why == is the wrong test for floats
  - Recognize infinity and NaN, and know that NaN compares unequal to everything
sources:
  - title: "cppreference: Floating types"
    url: https://en.cppreference.com/w/c/language/arithmetic_types#Real_floating_types
  - title: "Effective C, 2nd edition: Arithmetic types"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "N3220 (C23 working draft): Characteristics of floating types <float.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "What Every Computer Scientist Should Know About Floating-Point Arithmetic"
    url: https://docs.oracle.com/cd/E19957-01/806-3568/ncg_goldberg.html
    kind: article
    note: The canonical deep treatment of why floating-point behaves as it does.
  - title: "cppreference: float.h"
    url: https://en.cppreference.com/w/c/types/limits/FLT_MIN
    kind: reference
    note: The precision and range macros like FLT_DIG and DBL_DIG.
---

For a temperature, a coordinate or a price, you reach for `float` or `double`. They
look like the real numbers from maths, and most of the time they behave closely enough
that you forget they are not. Then a total comes out as `0.30000000000000004`, an
equality test that should pass fails, and a stray division yields `nan`. None of that
is a bug in your compiler. It is the IEEE 754 format doing what it is specified to do,
and this lesson is about seeing that format underneath the decimals.

## Not decimals, binary fractions

C has two main floating types. `float` is a 32-bit IEEE 754 binary number, good for
about 7 significant decimal digits, and `double` is a 64-bit one, good for about 16.
Both store a value as a sign, a binary exponent and a binary fraction, the mantissa.
The fraction being binary explains everything that follows. You cannot write 1/3
exactly in decimal, and in the same way you cannot write 1/10 exactly in binary. So
`0.1` is stored as the nearest representable value, slightly off, and the error shows
when you add:

```c
#include <stdio.h>

int main(void) {
    double a = 0.1, b = 0.2;
    printf("0.1 + 0.2 = %.17g\n", a + b);
    printf("0.3       = %.17g\n", 0.3);
    printf("equal? %d\n", (a + b) == 0.3);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra round.c -o round
$ ./round
0.1 + 0.2 = 0.30000000000000004
0.3       = 0.29999999999999999
equal? 0
```

Printed to 17 significant digits with `%.17g`, which is enough to show every bit of a
`double`, `0.1 + 0.2` and `0.3` are different numbers. Each was rounded to the nearest
`double`, and the two roundings do not land on the same value. This is why `==`
between computed floating values is almost always wrong. It asks whether two
approximations are bit-identical, which they rarely are. Compare with a tolerance
instead, by testing whether `fabs(x - y)` is smaller than an epsilon you choose for
the problem.

## How much precision, exactly

The header `<float.h>` names the limits of the floating types, the way `<limits.h>`
names the integer ones. `FLT_DIG` and `DBL_DIG` give the number of decimal digits that
always survive a round trip through each type, 6 and 15. That is a little below the 7
and 16 digits each type usually holds. The sizes tell you the formats:

```c
#include <stdio.h>
#include <float.h>

int main(void) {
    printf("float  is %d bytes, ~%d decimal digits\n", (int)sizeof(float), FLT_DIG);
    printf("double is %d bytes, ~%d decimal digits\n", (int)sizeof(double), DBL_DIG);

    float f = 16777217.0f;           /* 2^24 + 1 does not fit in float's 24-bit mantissa */
    printf("16777217 stored as float = %.1f\n", f);

    double tenth = 0.1;
    printf("0.1 as double = %.17g\n", tenth);
    printf("0.1 as float  = %.17g\n", (double)0.1f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra prec.c -o prec
$ ./prec
float  is 4 bytes, ~6 decimal digits
double is 8 bytes, ~15 decimal digits
16777217 stored as float = 16777216.0
0.1 as double = 0.10000000000000001
0.1 as float  = 0.10000000149011612
```

The output makes two points. First, `16777217`, which is 2^24 + 1, cannot be stored in
a `float`. Its mantissa has only 24 bits, so the value rounds down to 16777216. Past
2^24, a `float` cannot even represent every integer, which is why money and large
counts do not belong in one. Second, `0.1` as a `float` is further from a true tenth
than `0.1` as a `double`, because a `float` has fewer mantissa bits to spend. Prefer
`double` unless you have a specific reason, such as memory or a hardware format, to
accept `float`.

## Infinity and NaN

IEEE 754 reserves two kinds of special value, and C produces them without complaint.
Going past the largest value gives *infinity*. An operation with no meaningful answer,
such as `0.0 / 0.0`, gives *NaN*, short for "not a number":

```c
#include <stdio.h>

int main(void) {
    double big = 1e308;
    double inf = big * 10.0;        /* overflow produces infinity */
    double nan = 0.0 / 0.0;         /* 0/0 produces a NaN */
    printf("1e308 * 10 = %g\n", inf);
    printf("-1e308 * 10 = %g\n", -inf);
    printf("0.0 / 0.0 = %g\n", nan);
    printf("nan == nan ? %d\n", nan == nan);   /* a NaN equals nothing, not even itself */
    printf("nan != nan ? %d\n", nan != nan);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra special.c -o special
$ ./special
1e308 * 10 = inf
-1e308 * 10 = -inf
0.0 / 0.0 = -nan
nan == nan ? 0
nan != nan ? 1
```

Floating division by zero does not crash. It yields infinity or NaN. Integer division
by zero is different. It is undefined behaviour, and on x86-64 it kills the program
with a signal. The `-nan` line shows the sign bit of the NaN, which the x86-64
processor sets for this division. On an Arm machine the line says `nan`. The sign of a
NaN carries no meaning. The defining property of NaN is in the last two lines. A NaN
compares unequal to everything, itself included. That gives a portable test for it
without a library call, because `x != x` is true only when `x` is a NaN. It also means
a NaN spoils a chain of comparisons without any error, so a `<` test that you expected
to sort values can do nothing useful when one of them is NaN.

## Check yourself

```quiz
id: why-not-equal
question: Why does `0.1 + 0.2 == 0.3` evaluate to false?
options:
  - text: "`0.1`, `0.2` and `0.3` are each rounded to the nearest binary value, and the sum's rounding differs from `0.3`'s."
    correct: true
    why: None of the three is exact in binary, and the roundings do not coincide.
  - text: "The compiler computes the sum at lower precision than the literal."
    why: Both are `double`. The mismatch comes from rounding binary fractions, not from a difference in precision.
  - text: "`==` always returns false for floating types."
    why: "`==` can be true for exactly representable values, as in `0.5 == 0.25 + 0.25`. It is the inexact values that fail."
  - text: "It is undefined behaviour."
    why: It is fully defined. The result is false because the values differ.
explain: "Binary floating-point cannot store 0.1, 0.2 or 0.3 exactly. Compare with a tolerance, not `==`."
```

```quiz
id: trace-nan
question: "`double x = 0.0 / 0.0; printf(\"%d %d\\n\", x == x, x != x);`. What prints?"
options:
  - text: "0 1"
    correct: true
    why: "`0.0/0.0` is a NaN, which compares unequal to everything, so `x == x` is false and `x != x` is true."
  - text: "1 0"
    why: A NaN is not equal to itself, so the results are the reverse of an ordinary number's.
  - text: "1 1"
    why: Exactly one of `==` and `!=` is true. They cannot both hold.
  - text: "The program crashes on divide by zero."
    why: Floating division by zero yields NaN or infinity, not a crash. Integer division by zero is the one that can crash.
explain: "A NaN equals nothing, so `x != x` is the portable NaN test."
```

```quiz
id: float-range
question: Why can a `float` not store the integer 16777217 exactly?
options:
  - text: Its 24-bit mantissa cannot represent every integer past 2^24, so the value rounds.
    correct: true
    why: A `float` has 24 bits of significand, and beyond 2^24 the representable integers are more than 1 apart.
  - text: "16777217 is larger than `FLT_MAX`."
    why: "`FLT_MAX` is about 3.4e38. The problem is precision, not range."
  - text: A `float` cannot hold integers at all.
    why: It holds integers exactly up to 2^24, and the gaps open only beyond that.
  - text: The literal needed an `f` suffix to be a `float`.
    why: It has the suffix. The rounding comes from the 24-bit mantissa.
explain: "Precision, not range: past 2^24 a `float`'s representable integers are more than 1 apart."
```

## Build it yourself

```task
id: show-rounding
title: Show the rounding error
goal: |
  In `~/lab/types-and-arithmetic/rounding`, write `main.c` that adds `0.1` and `0.2`
  as `double`, prints the sum to 17 significant digits, and prints whether it equals
  `0.3` as a 0 or 1. It must print exactly:

  ```
  0.1 + 0.2 = 0.30000000000000004
  equals 0.3 ? 0
  ```
hints:
  - "`%.17g` prints enough digits to show every bit of a `double`."
  - "An equality test like `sum == 0.3` yields an `int` 0 or 1 that `%d` can print."
folder: /home/learner/lab/types-and-arithmetic/rounding
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/rounding
  [ -f /home/learner/lab/types-and-arithmetic/rounding/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/rounding/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("0.1 + 0.2 = 0.3\n");
      printf("equals 0.3 ? 1\n");
      return 0;
  }
  C
checks:
  - name: the sum and the equality test are printed truthfully
    run: cy-run /home/learner/lab/types-and-arithmetic/rounding
    expect: |-
      0.1 + 0.2 = 0.30000000000000004
      equals 0.3 ? 0
solution: |
  cd /home/learner/lab/types-and-arithmetic/rounding
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      double got = 0.1 + 0.2;
      printf("0.1 + 0.2 = %.17g\n", got);
      printf("equals 0.3 ? %d\n", got == 0.3);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Comparing floating values with `==` is common enough that the compiler has a warning
for it. It is off by default, even under `-Wall -Wextra`, and you switch it on with
`-Wfloat-equal`:

```console
$ gcc -std=c23 -Wall -Wextra -Wfloat-equal eq.c -o eq
eq.c: In function 'main':
eq.c:4:26: warning: comparing floating-point with '==' or '!=' is unsafe [-Wfloat-equal]
    4 |     printf("%d\n", total == 0.3);
      |                          ^~
```

The deeper mistake is using a `float` or `double` for money. A price of `0.10` cannot
be stored exactly, so every sum carries a little rounding error, and totals drift by a
cent. Keep money in an integer count of the smallest unit, such as cents, or in a
scaled fixed-point integer, and convert to floating point only for display.
````
