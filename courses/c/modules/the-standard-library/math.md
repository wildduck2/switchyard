---
id: math
title: Math and the FP environment
summary: "Use <math.h> and detect when a function fails: a domain error sets errno to EDOM and returns NaN, a range error sets ERANGE, and the floating-point environment records the same failures as sticky exception flags."
minutes: 18
objectives:
  - Call <math.h> functions and recognise NaN and infinity in their results
  - Detect a domain error (errno EDOM) and a range error (errno ERANGE)
  - Read the floating-point exception flags with <fenv.h>, and know what each compiler does with the FENV_ACCESS pragma
sources:
  - title: "cppreference: Common mathematical functions"
    url: https://en.cppreference.com/w/c/numeric/math
  - title: "cppreference: Floating-point environment"
    url: https://en.cppreference.com/w/c/numeric/fenv
  - title: "N3220 (C23 working draft): 7.12 Mathematics <math.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "man7: math_error(7)"
    url: https://man7.org/linux/man-pages/man7/math_error.7.html
    kind: reference
    note: How glibc reports math errors through errno and the exception flags, and the math_errhandling macro.
  - title: "cppreference: fetestexcept"
    url: https://en.cppreference.com/w/c/numeric/fenv/fetestexcept
    kind: reference
    note: The function that reads the sticky FE_ flags, with the full list of exceptions.
---

Integer division by zero is undefined behaviour. On x86-64 it kills the program with
`SIGFPE`, and on Arm64 the instruction quietly gives 0. Floating-point division by zero is
different. GCC and Clang on Linux follow IEEE 754 arithmetic, where it gives an infinity and
the program keeps going. The functions in `<math.h>` are built the same way, to keep going
past the points where the maths runs out, such as `sqrt` of a negative, `log` of zero or
`exp` of a huge argument. Each has a defined answer, a special value or a saturated one, and
each leaves a record that it happened. There are two records, `errno` and the floating-point
exception flags, and a careful program reads at least one of them. This lesson triggers the
failures on purpose and reads both.

## Domain and range errors

A *domain error* is an argument the function has no answer for, as `sqrt(-1.0)` has no real
root. The function returns a *NaN*, "not a number", and sets `errno` to `EDOM`. A *range
error* is an answer too large or too small to represent. `exp(1000.0)` overflows, so the
function returns infinity and sets `errno` to `ERANGE`. `dom.c` triggers both, plus the pole
at `log(0)`:

```c
#include <stdio.h>
#include <math.h>
#include <errno.h>
#include <string.h>

int main(void) {
    errno = 0;
    double r = sqrt(-1.0);               /* no real root: a domain error */
    printf("sqrt(-1) = %g, errno=%d (%s)\n", r, errno, strerror(errno));

    errno = 0;
    double big = exp(1000.0);            /* too large to represent: a range error */
    printf("exp(1000) = %g, errno=%d (%s)\n", big, errno, strerror(errno));

    errno = 0;
    double l = log(0.0);                 /* pole: another range error */
    printf("log(0) = %g, errno=%d (%s)\n", l, errno, strerror(errno));

    printf("isnan(sqrt(-1)) = %d, isinf(exp(1000)) = %d\n", isnan(r), isinf(big));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra dom.c -o dom -lm
$ ./dom
sqrt(-1) = -nan, errno=33 (Numerical argument out of domain)
exp(1000) = inf, errno=34 (Numerical result out of range)
log(0) = -inf, errno=34 (Numerical result out of range)
isnan(sqrt(-1)) = 1, isinf(exp(1000)) = 1
```

`errno` 33 is `EDOM` and 34 is `ERANGE` on Linux, but never hard-code the numbers. Compare
against the named macros. The `-nan` is how glibc prints a NaN whose sign bit is set, which is
the NaN an x86-64 processor produces. On Arm64 the same line reads `nan`. Either way it is a
NaN, and the sign means nothing.

The math functions live in a separate library on Linux, `libm`, so the link line needs `-lm`.
Leave it off, and the linker cannot find them:

```console
$ gcc -std=c23 -Wall -Wextra dom.c -o dom
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/cclbSXPX.o: in function `main':
dom.c:(.text+0x18): undefined reference to `sqrt'
/usr/bin/aarch64-linux-gnu-ld.bfd: dom.c:(.text+0x60): undefined reference to `exp'
/usr/bin/aarch64-linux-gnu-ld.bfd: dom.c:(.text+0xa0): undefined reference to `log'
collect2: error: ld returned 1 exit status
```

That run is from an Arm64 machine, which is why the linker is `aarch64-linux-gnu-ld.bfd`.
Two more points. You cannot test a NaN with `==`, because a NaN compares unequal to
everything, itself included, so the library gives you `isnan` and `isinf` to ask directly.
And as with `strtol`, you must set `errno = 0` before the call, because a successful call
does not clear it.

## The floating-point environment

`errno` is one record, and the hardware keeps another. Every floating-point operation can
raise a sticky *exception flag* in the *floating-point environment* from `<fenv.h>`, and the
flag stays set until you clear it. `FE_INVALID` marks an operation like `sqrt(-1)`,
`FE_DIVBYZERO` a pole, `FE_OVERFLOW` and `FE_UNDERFLOW` a range problem, and `FE_INEXACT` any
result that had to be rounded. You clear them with `feclearexcept` and test them with
`fetestexcept`, as `fenv2.c` does:

```c
#include <stdio.h>
#include <math.h>
#include <fenv.h>

int main(void) {
    volatile double x = -1.0, third = 3.0;   /* volatile: force the work to run, not fold */
    feclearexcept(FE_ALL_EXCEPT);
    volatile double r = 1.0 / third;
    volatile double o = sqrt(x);
    (void)r; (void)o;

    if (fetestexcept(FE_INEXACT))   puts("FE_INEXACT raised");
    if (fetestexcept(FE_INVALID))   puts("FE_INVALID raised");
    if (fetestexcept(FE_DIVBYZERO)) puts("FE_DIVBYZERO raised");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra fenv2.c -o fenv2 -lm
$ ./fenv2
FE_INEXACT raised
FE_INVALID raised
```

`1.0 / 3.0` cannot be stored exactly, so it raised `FE_INEXACT`, and `sqrt(-1.0)` raised
`FE_INVALID`. The `volatile` qualifiers matter. Without them the compiler could compute these
constants while compiling, and no flag would be raised at run time, because no floating-point
work would run. The exception flags see only operations the program performs.

## Where GCC and Clang differ

The standard says a program that reads the exception flags should first announce it with
`#pragma STDC FENV_ACCESS ON`, so that the optimizer does not move floating-point work across
the reads. Adding that pragma after the includes of `fenv2.c` gives `fenv.c`:

```c
#include <stdio.h>
#include <math.h>
#include <fenv.h>

#pragma STDC FENV_ACCESS ON

int main(void) {
    volatile double x = -1.0, third = 3.0;   /* volatile: force the work to run, not fold */
    feclearexcept(FE_ALL_EXCEPT);
    volatile double r = 1.0 / third;
    volatile double o = sqrt(x);
    (void)r; (void)o;

    if (fetestexcept(FE_INEXACT))   puts("FE_INEXACT raised");
    if (fetestexcept(FE_INVALID))   puts("FE_INVALID raised");
    if (fetestexcept(FE_DIVBYZERO)) puts("FE_DIVBYZERO raised");
    return 0;
}
```

The two compilers treat the pragma differently:

```console
$ gcc -std=c23 -Wall -Wextra fenv.c -o fenv -lm
fenv.c:5: warning: ignoring '#pragma STDC FENV_ACCESS' [-Wunknown-pragmas]
    5 | #pragma STDC FENV_ACCESS ON
```

GCC does not implement the pragma and warns that it is ignoring it. Clang implements it and
says nothing:

```console
$ clang -std=c23 -Wall -Wextra fenv.c -o fenvc -lm
$
```

Both programs print the same two flags. GCC's manual says it behaves as if the pragma were
off, unless you build with `-frounding-math`. The practical lesson is that on GCC you keep the
optimizer honest with `volatile`, as above, instead of relying on the pragma, and you do not
treat its warning as a sign that your code is broken.

## Check yourself

```quiz
id: domain-vs-range
question: "`errno = 0; double r = sqrt(-1.0);`. What are `r` and `errno`?"
options:
  - text: "r is a NaN and errno is EDOM."
    correct: true
    why: A negative argument to sqrt has no real root, a domain error, so it returns NaN and sets EDOM.
  - text: "r is 0.0 and errno is 0."
    why: sqrt does not return 0 for a negative input. It signals a domain error.
  - text: "r is infinity and errno is ERANGE."
    why: Infinity and ERANGE are the range-error outcome, as from exp(1000). A negative sqrt is a domain error.
  - text: The program traps and exits.
    why: Floating-point domain errors do not trap by default. They return NaN and set errno.
explain: "No real answer means a domain error, NaN plus EDOM. A result outside the representable range is the other case, infinity plus ERANGE."
```

```quiz
id: trace-nan-compare
question: "After `double r = sqrt(-1.0);`, what do `r == r` and `isnan(r)` evaluate to?"
options:
  - text: "0 and 1."
    correct: true
    why: r is a NaN, which compares unequal to everything including itself, so r == r is 0, and isnan(r) is 1.
  - text: "1 and 1."
    why: A NaN is never equal to itself, so r == r is 0, not 1.
  - text: "1 and 0."
    why: Both are wrong. r == r is 0 for a NaN, and isnan(r) is 1.
  - text: "0 and 0."
    why: isnan(r) is 1 for a NaN. It is the reliable test, since == cannot detect one.
explain: "A NaN is unequal to everything, so `r == r` is false. That is why `isnan` exists, and why you never test for NaN with `==`."
```

## Build it yourself

```task
id: safe-sqrt
title: A square root that reports a domain error
goal: |
  In `~/lab/the-standard-library/root`, finish `safe_sqrt()` in `root.c`. It takes a
  `double x` and a `double *out`, and when `x` is zero or positive it writes `sqrt(x)`
  through `out` and returns 0. When `x` is negative, a domain error, it returns -1 and
  leaves `*out` untouched. The starter calls `sqrt` blindly and reports no error.
hints:
  - "Set `errno = 0` before `sqrt(x)`, then check `errno == EDOM`, or just test `x < 0` first."
  - "`<math.h>` declares `sqrt`, and the project's `ldflags` file already links `-lm` for you."
  - "On the error path, return -1 without writing through `out`."
folder: /home/learner/lab/the-standard-library/root
setup: |
  mkdir -p /home/learner/lab/the-standard-library/root
  cd /home/learner/lab/the-standard-library/root
  [ -f ldflags ] || printf -- '-lm\n' > ldflags   # link <math.h>'s library
  [ -f root.h ] || cat > root.h <<'H'
  int safe_sqrt(double x, double *out);
  H
  [ -f root.c ] || cat > root.c <<'C'
  #include <math.h>
  #include "root.h"

  /* BUG: never checks the domain; writes NaN for a negative x and claims success. */
  int safe_sqrt(double x, double *out) {
      *out = sqrt(x);
      return 0;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "root.h"
  int main(void) {
      double r;
      if (safe_sqrt(16.0, &r) == 0) printf("%g\n", r);
      return 0;
  }
  M
checks:
  - name: non-negative inputs succeed and negatives are rejected
    run: |
      cy-test /home/learner/lab/the-standard-library/root <<'T'
      #include <cy/assert.h>
      #include "root.h"
      CY_TEST(nonnegative_ok) {
          double r = -1.0;
          CY_ASSERT_EQ(safe_sqrt(16.0, &r), 0);
          CY_ASSERT_EQ(r, 4.0);
          CY_ASSERT_EQ(safe_sqrt(0.0, &r), 0);
          CY_ASSERT_EQ(r, 0.0);
      }
      CY_TEST(negative_rejected) {
          double r = 2.0;
          CY_ASSERT_EQ(safe_sqrt(-1.0, &r), -1);
          CY_ASSERT_EQ(r, 2.0);          /* out left untouched */
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-standard-library/root
  cat > root.c <<'C'
  #include <math.h>
  #include "root.h"

  int safe_sqrt(double x, double *out) {
      if (x < 0.0) return -1;        /* domain error: no real root */
      *out = sqrt(x);
      return 0;
  }
  C
  cy-build .
```

````mistakes
A common attempt checks the result instead of the input, and gets the NaN test backward:

```c
double r = sqrt(x);
if (r == NAN) return -1;   /* never true: NaN is unequal to everything, NAN included */
*out = r;
return 0;
```

`r == NAN` is always false, because a NaN never compares equal to anything, so the bad value
goes straight through. The reliable tests are `isnan(r)` after the call or, as in the
solution, checking `x < 0.0` before the call so that the domain error never happens. Use
`isnan`, never `== NAN`.
````
