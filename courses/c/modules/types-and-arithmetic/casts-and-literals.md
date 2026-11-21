---
id: casts-and-literals
title: Casts and literal types
summary: Know the type a literal already has and how a suffix changes it, and use an explicit cast deliberately, aware of what truncation or narrowing it performs.
minutes: 17
objectives:
  - State the type of an integer or floating literal and change it with U, L and f suffixes
  - Predict what an explicit cast does, including truncation toward zero and narrowing wrap
  - Tell an implicit conversion the compiler warns about from an explicit cast that silences it
sources:
  - title: "cppreference: Integer constant"
    url: https://en.cppreference.com/w/c/language/integer_constant
  - title: "cppreference: Cast operator"
    url: https://en.cppreference.com/w/c/language/cast
  - title: "N3220 (C23 working draft): Constants and conversions"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "cppreference: Floating constant"
    url: https://en.cppreference.com/w/c/language/floating_constant
    kind: reference
    note: The suffixes f and L and the default double type of a floating literal.
  - title: "SEI CERT C: INT31-C, ensure a conversion does not lose data"
    url: https://wiki.sei.cmu.edu/confluence/display/c/INT31-C.+Ensure+that+integer+conversions+do+not+result+in+data+loss+or+misinterpretation
    kind: article
    note: When a cast is safe and when it hides a real loss.
---

Every literal you write already has a type, chosen by rules you rarely think about,
and every cast you write changes a type on purpose, sometimes losing data on the way.
Much of C's integer and floating weirdness traces back to one of the two: a literal
that was wider or more unsigned than you assumed, or a cast that dropped the top of a
value without a word. This lesson pins down both, so that your arithmetic happens in
the type you intended.

## A literal has a type before you use it

An integer literal with no suffix gets the first type from a list that can hold it.
For a plain decimal the list is `int`, then `long`, then `long long`. So `5` is an
`int`, but `2147483648`, one past `INT_MAX`, skips `int` and becomes a `long`. A hex or
octal literal may also pick an unsigned type when the signed one is too small, which
often surprises people. Suffixes choose the type for you: `U` for unsigned, `L` for
`long`, `LL` for `long long`, and combinations such as `UL`. A floating literal is a
`double` by default, `f` makes it a `float`, and `L` a `long double`:

```c
#include <stdio.h>

int main(void) {
    printf("sizeof 1        = %d\n", (int)sizeof(1));
    printf("sizeof 1L       = %d\n", (int)sizeof(1L));
    printf("sizeof 1U       = %d\n", (int)sizeof(1U));
    printf("sizeof 0x80000000 = %d (unsigned), value %u\n", (int)sizeof(0x80000000), 0x80000000);
    printf("sizeof 2147483648 = %d (decimal promotes to long)\n", (int)sizeof(2147483648));
    printf("sizeof 1.0  = %d (double)\n", (int)sizeof(1.0));
    printf("sizeof 1.0f = %d (float)\n", (int)sizeof(1.0f));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra lit.c -o lit
$ ./lit
sizeof 1        = 4
sizeof 1L       = 8
sizeof 1U       = 4
sizeof 0x80000000 = 4 (unsigned), value 2147483648
sizeof 2147483648 = 8 (decimal promotes to long)
sizeof 1.0  = 8 (double)
sizeof 1.0f = 4 (float)
```

Two of those lines need a closer look. `0x80000000` is 4 bytes but unsigned. It does
not fit a signed 32-bit `int`, whose maximum is `0x7FFFFFFF`, so as a hex literal it
may become `unsigned int`, and it did. The same value written in decimal,
`2147483648`, may not become unsigned, so it moves up to `long`, 8 bytes, instead.
Because of that difference, a bit mask like `0x80000000` can pull a whole expression
into unsigned arithmetic, with the sign surprises from the conversions lesson. When
you mean a specific type, write the suffix.

## A cast is a deliberate conversion

An explicit *cast*, `(type)value`, converts a value to the named type on purpose.
Casting a floating value to an integer truncates toward zero instead of rounding, and
casting to a narrower integer keeps only the low bits:

```c
#include <stdio.h>

int main(void) {
    printf("(int)3.9   = %d\n", (int)3.9);      /* truncates toward zero */
    printf("(int)-3.9  = %d\n", (int)-3.9);
    printf("(unsigned char)300 = %d\n", (unsigned char)300);

    long big = 2147483648;                       /* too big for int: literal is long */
    printf("2147483648 fits in long = %ld\n", big);

    float f = (float)123456789;                  /* precision lost: 24-bit mantissa */
    printf("(float)123456789 = %.1f\n", (double)f);

    double half = 7 / 2;                          /* integer division first, then widen */
    double real = 7 / 2.0;                         /* 2.0 makes it double division */
    printf("7 / 2 = %g, 7 / 2.0 = %g\n", half, real);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra casts.c -o casts
$ ./casts
(int)3.9   = 3
(int)-3.9  = -3
(unsigned char)300 = 44
2147483648 fits in long = 2147483648
(float)123456789 = 123456792.0
7 / 2 = 3, 7 / 2.0 = 3.5
```

`(int)3.9` is `3` and `(int)-3.9` is `-3`. Truncation drops the fraction and moves
toward zero, which is neither rounding nor flooring. `(unsigned char)300` is `44`, 300
modulo 256. The `long` line shows that `2147483648` fits once the variable is wide
enough. `(float)123456789` prints `123456792.0`, because a `float`'s 24-bit mantissa
cannot hold every integer that large, so the cast rounds to the nearest one it can.
The last line is a trap almost everyone falls into once. `7 / 2` is integer division,
which gives `3`, and assigning it to a `double` cannot recover the lost half, so
`half` is `3`. Make at least one operand floating, as in `7 / 2.0`, or cast an operand
before the division, and you get `3.5`.

## When a cast hides a bug (and when it states intent)

The compiler warns about many implicit narrowing conversions if you ask with
`-Wconversion`. An explicit cast silences that warning, which cuts both ways. A cast
can mark a conversion you intend, or it can hide a real loss. Here the implicit
narrowing gets a warning:

```c
int big = 300;
uint8_t truncated = big;         /* narrowing: loses the high bits */
```

```console
$ gcc -std=c23 -Wall -Wextra -Wconversion narrow.c -o narrow
narrow.c: In function 'main':
narrow.c:5:25: warning: conversion from 'int' to 'uint8_t' {aka 'unsigned char'} may change value [-Wconversion]
    5 |     uint8_t truncated = big;
      |                         ^~~
```

Clang reports the same thing under its own flag name, `-Wimplicit-int-conversion`:

```console
$ clang -std=c23 -Wall -Wextra -Wconversion narrow.c -o narrow
narrow.c:5:25: warning: implicit conversion loses integer precision: 'int' to 'uint8_t' (aka 'unsigned char') [-Wimplicit-int-conversion]
    5 |     uint8_t truncated = big;
      |             ~~~~~~~~~   ^~~
1 warning generated.
```

Adding `(uint8_t)` makes the warning go away, because you have told the compiler the
narrowing is intentional. Only do that when it is. A cast that silences a warning you
have not thought about is how a real truncation ships. Often the better move is not to
cast at all, but to pick a type wide enough that no narrowing happens.

## Check yourself

```quiz
id: literal-unsigned
question: "Why is `0x80000000` an `unsigned int` while `2147483648` is a `long` (both are 2^31)?"
options:
  - text: "A hex literal may choose an unsigned type when the signed one is too small. A decimal literal may not, so it widens to `long`."
    correct: true
    why: The lists of candidate types differ. Hex and octal allow unsigned steps, and plain decimal does not.
  - text: "They are the same type, and `sizeof` reports them differently."
    why: They are different types, which is why mixing them changes an expression's signedness.
  - text: "`0x80000000` is negative, so it must be unsigned."
    why: It is not negative. It is a positive value that does not fit a signed 32-bit `int`, so the hex rules pick `unsigned int`.
  - text: "The `0x` prefix always forces unsigned."
    why: It allows unsigned only when needed, and `0x10` is a plain `int`.
explain: "Hex and octal literals may step to an unsigned type. Decimal literals step only through signed types, widening to `long`."
```

```quiz
id: trace-int-divide
question: "`double r = 7 / 2; printf(\"%g\\n\", r);`. What prints?"
options:
  - text: "3"
    correct: true
    why: "`7 / 2` is integer division (both operands are `int`), giving 3, and assigning to a `double` cannot recover the lost 0.5."
  - text: "3.5"
    why: That needs a floating operand, as in `7 / 2.0`. Here the division happens in `int` first.
  - text: "4"
    why: Integer division truncates toward zero instead of rounding, so `7 / 2` is 3.
  - text: "3.0"
    why: The value is 3, which `%g` prints as `3`. What matters is the lost half, not the formatting.
explain: "The division is done before the assignment. Make an operand floating (`7 / 2.0`) to divide in `double`."
```

```quiz
id: cast-truncate
question: "What is `(int)-3.9`?"
options:
  - text: "-3"
    correct: true
    why: A float-to-int cast truncates toward zero, dropping the fraction, so -3.9 becomes -3.
  - text: "-4"
    why: That is flooring. A cast truncates toward zero, which for a negative value means rounding up.
  - text: "-3.9"
    why: The result is an `int`, so the fractional part is gone.
  - text: "4"
    why: The sign is kept. Truncation toward zero gives -3.
explain: "Casting a floating value to an integer truncates toward zero, not toward negative infinity."
```

## Build it yourself

```task
id: honest-average
title: An average that keeps its fraction
goal: |
  `~/lab/types-and-arithmetic/average/main.c` averages two integer readings, 7 and 2,
  but computes `(hi + lo) / 2` in integer arithmetic, so it prints `4` instead of the
  real `4.5`. Fix the division so it happens in `double`, and the program prints
  exactly:

  ```
  average = 4.5
  ```
hints:
  - "`(hi + lo) / 2` divides two `int` values, truncating before the result reaches the `double`."
  - "Making the divisor a floating literal, `2.0`, or casting an operand first, does the division in `double`."
folder: /home/learner/lab/types-and-arithmetic/average
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/average
  [ -f /home/learner/lab/types-and-arithmetic/average/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/average/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int hi = 7, lo = 2;
      double average = (hi + lo) / 2;
      printf("average = %g\n", average);
      return 0;
  }
  C
checks:
  - name: the average keeps its fractional part
    run: cy-run /home/learner/lab/types-and-arithmetic/average
    expect: "average = 4.5"
solution: |
  cd /home/learner/lab/types-and-arithmetic/average
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int hi = 7, lo = 2;
      double average = (hi + lo) / 2.0;
      printf("average = %g\n", average);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The tempting wrong fix is to cast the whole result:

```c
double average = (double)((hi + lo) / 2);   /* still 4.0: the division already truncated */
```

The cast runs too late. `(hi + lo) / 2` is computed in `int` first, giving `4`, and
casting that `4` to `double` gives `4.0`, not `4.5`. The fraction is gone before the
cast sees the value. A cast converts only the value it is given, so the conversion has
to happen before the operation that loses data. Cast an operand, as in
`(double)(hi + lo) / 2`, or write a floating divisor, `/ 2.0`.
````
