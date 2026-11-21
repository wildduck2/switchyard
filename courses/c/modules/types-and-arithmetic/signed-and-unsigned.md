---
id: signed-and-unsigned
title: Signed overflow and unsigned wrap
summary: Signed overflow is undefined behaviour the optimizer may assume never happens, while unsigned arithmetic wraps cleanly. Check either kind safely with <stdckdint.h>.
minutes: 18
objectives:
  - Explain why signed overflow is undefined behaviour and unsigned overflow is defined wraparound
  - Catch a signed overflow at run time with the undefined-behaviour sanitizer
  - Detect an overflow before it happens with ckd_add, ckd_sub and ckd_mul
sources:
  - title: "N3220 (C23 working draft): Checked integer arithmetic"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: stdckdint.h"
    url: https://en.cppreference.com/w/c/numeric/stdckdint
  - title: "cppreference: Arithmetic operators"
    url: https://en.cppreference.com/w/c/language/operator_arithmetic
resources:
  - title: "Clang: UndefinedBehaviorSanitizer"
    url: https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
    kind: docs
    note: Every check `-fsanitize=undefined` turns on, including signed overflow.
  - title: "SEI CERT C: INT32-C, ensure operations do not overflow"
    url: https://wiki.sei.cmu.edu/confluence/display/c/INT32-C.+Ensure+that+operations+on+signed+integers+do+not+result+in+overflow
    kind: article
    note: The rule and its correct patterns, one of which is `<stdckdint.h>`.
---

Two integers add to a value too big for their type. What happens next depends on
whether the type is signed or unsigned. For unsigned types the standard defines the
answer, and it is the same everywhere. For signed types there is no defined answer at
all, and that one fact shapes how C programs are optimized, miscompiled and exploited.
This lesson draws the line between the two and gives you the C23 tool that keeps you
on the safe side of it.

## Unsigned wraps, and that is a promise

Unsigned arithmetic is modular. A type of N bits computes every result modulo 2^N, so
going past the top wraps to the bottom, and going below zero wraps to the top. This
behaviour is defined and portable, and you can rely on it:

```c
#include <stdio.h>
#include <limits.h>

int main(void) {
    unsigned counter = UINT_MAX;
    printf("UINT_MAX + 1 = %u\n", counter + 1);     /* defined: wraps to 0 */
    printf("0u - 1      = %u\n", 0u - 1);            /* defined: wraps to UINT_MAX */
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra wrap.c -o wrap
$ ./wrap
UINT_MAX + 1 = 0
0u - 1      = 4294967295
```

Wraparound is often what you want. Hash functions, ring buffers and sequence numbers
rely on it. The cost is that it is silent. Nothing warns you that a count rolled over,
so when a value should never pass the end of its range, you still have to check.

## Signed overflow is undefined behaviour

Signed integers have no such rule. When a signed operation produces a value outside
the type's range, the result is *undefined behaviour*, and the standard imposes no
requirement at all. The program may wrap, may trap, may produce a nonsense value, or
may be miscompiled around the assumption that the overflow never happened. Testing
alone cannot make you safe, because a debug build and an optimized build can differ.

The way to find signed overflow is a sanitizer. Compile with `-fsanitize=undefined`,
the undefined behaviour sanitizer (UBSan), and the overflow is reported the moment it
occurs:

```c
#include <stdio.h>
#include <limits.h>

int main(void) {
    int seq = INT_MAX;
    int next = seq + 1;            /* undefined: signed overflow */
    printf("next = %d\n", next);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -fsanitize=undefined ovf.c -o ovf
$ ./ovf
ovf.c:6:9: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
next = -2147483648
```

UBSan named the file, the line and column, the operation and the type. Then the
program kept running and printed `-2147483648`, because this build happened to wrap.
That value is not guaranteed. Add `-fno-sanitize-recover=all` and the program aborts
at the overflow instead of carrying on, which is what you want in a test suite.

Why leave signed overflow undefined? Because if overflow cannot happen, the optimizer
may assume `x + 1 > x` is always true, simplify loops whose counters it can then
reason about, and drop bounds checks it can prove redundant. That is a real gain in
speed, paid for with a sharp edge. The rule is to never let a signed computation
overflow, and to check first whenever you are not sure it cannot.

## Checking first with <stdckdint.h>

C23 adds `<stdckdint.h>`, with three type-generic macros that do the arithmetic and
tell you whether it overflowed, in one step and with no undefined behaviour: `ckd_add`,
`ckd_sub` and `ckd_mul`. Each takes the address of a result variable and two operands.
It stores the result, wrapped to fit the result's type, and returns `true` when the
mathematical result did not fit:

```c
#include <stdio.h>
#include <stdint.h>
#include <stdckdint.h>

int main(void) {
    int32_t a = 2000000000, b = 2000000000, sum;
    bool overflowed = ckd_add(&sum, a, b);
    printf("2000000000 + 2000000000: overflow=%d sum=%d\n", overflowed, sum);

    int32_t ok = 0;
    bool fine = ckd_add(&ok, 2000000000, 100000000);
    printf("2000000000 + 100000000: overflow=%d sum=%d\n", fine, ok);

    uint8_t small;
    bool wrapped = ckd_mul(&small, (uint8_t)16, (uint8_t)16);
    printf("16 * 16 into uint8_t: overflow=%d value=%d\n", wrapped, small);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra ckd.c -o ckd
$ ./ckd
2000000000 + 2000000000: overflow=1 sum=-294967296
2000000000 + 100000000: overflow=0 sum=2100000000
16 * 16 into uint8_t: overflow=1 value=0
```

The `&sum` passes the variable's address so that the macro can write the result into
it. Addresses come properly in the pointers module, and here `&sum` only means "where
to put the answer". The return value is the signal, and `overflow=1` means you must not
trust `sum`. Look at the third case. `16 * 16` is 256, which does not fit in a
`uint8_t`, so `ckd_mul` reports an overflow even though the types are unsigned. It
checks the mathematical result against the result type, so it catches a value that
would be cut down without a word. That makes it the clean way to size a buffer or add
up lengths. Compute into a wide enough type, or check each operation, before anything
can go wrong.

## Check yourself

```quiz
id: unsigned-underflow
question: "`unsigned x = 0; x = x - 1;`. What is `x`, and is it defined?"
options:
  - text: "4294967295, and it is fully defined."
    correct: true
    why: Unsigned arithmetic wraps modulo 2^32, so 0 - 1 is UINT_MAX, a defined result.
  - text: "-1, printed as a signed value."
    why: An unsigned variable has no negative values, so 0 - 1 wraps to the top of its range.
  - text: "It is undefined behaviour."
    why: Only signed overflow is undefined. Unsigned wraparound is specified.
  - text: "0, because it cannot go below zero."
    why: It does not stop at zero. It wraps to the maximum.
explain: "Unsigned types are modular. `0 - 1` is `2^32 - 1`, defined and portable."
```

```quiz
id: trace-signed-overflow
question: "`int x = INT_MAX; int y = x + 1;`. Built without a sanitizer, what is guaranteed about `y`?"
options:
  - text: "Nothing: the addition is undefined behaviour, so no value is guaranteed."
    correct: true
    why: Signed overflow is undefined. The program may wrap, trap, or be optimized on the assumption that it never happens.
  - text: "`y` is INT_MIN, because the bits wrap around."
    why: It may come out that way, but it is not guaranteed. Relying on it means relying on undefined behaviour.
  - text: "`y` is INT_MAX, because the value cannot grow."
    why: No rule caps the value at the maximum. The behaviour is undefined.
  - text: "The program always crashes."
    why: Even UBSan only reports it, unless you add `-fno-sanitize-recover=all`, and a plain build may misbehave without a word.
explain: "Undefined means no guarantee at all. Use UBSan to catch it, or `<stdckdint.h>` to avoid it."
```

```quiz
id: ckd-return
question: What does `ckd_mul(&r, a, b)` return, and what is in `r` afterward?
options:
  - text: "`true` when the product did not fit the result type, and `r` holds the wrapped result either way."
    correct: true
    why: The return value flags the overflow. The result is always stored, wrapped if it overflowed.
  - text: "The product, with `r` unused."
    why: It returns a `bool` overflow flag, and the product goes into `r`.
  - text: "`true` always, since multiplication can overflow."
    why: It returns `true` only when this particular multiplication overflowed.
  - text: "`false` and leaves `r` unchanged on overflow."
    why: It returns `true` on overflow and still writes the wrapped result to `r`.
explain: "The `ckd_*` macros store the wrapped result and return whether the real result overflowed the destination type."
```

## Build it yourself

```task
id: catch-overflow
title: Catch a multiply that overflows
goal: |
  `~/lab/types-and-arithmetic/overflow/main.c` multiplies two `int32_t` values with
  plain `*` and always reports `overflow=0`, even when the product does not fit. Use
  `ckd_mul` from `<stdckdint.h>` so the program prints the real overflow flag. It
  must print exactly:

  ```
  100000 * 100000 overflow=1 total=1410065408
  ```
hints:
  - "`#include <stdckdint.h>` gives `ckd_mul(&result, a, b)`, which returns `true` on overflow."
  - "Pass the address of your result variable as the first argument, then the two factors."
folder: /home/learner/lab/types-and-arithmetic/overflow
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/overflow
  [ -f /home/learner/lab/types-and-arithmetic/overflow/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/overflow/main.c <<'C'
  #include <stdio.h>
  #include <stdint.h>

  int main(void) {
      int32_t a = 100000, b = 100000;
      int32_t total = a * b;
      printf("%d * %d overflow=0 total=%d\n", a, b, total);
      return 0;
  }
  C
checks:
  - name: the program reports the real overflow flag
    run: cy-run /home/learner/lab/types-and-arithmetic/overflow
    expect: "100000 * 100000 overflow=1 total=1410065408"
solution: |
  cd /home/learner/lab/types-and-arithmetic/overflow
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdint.h>
  #include <stdckdint.h>

  int main(void) {
      int32_t a = 100000, b = 100000, total;
      bool overflowed = ckd_mul(&total, a, b);
      printf("%d * %d overflow=%d total=%d\n", a, b, overflowed, total);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A size computation that overflows is a security bug, not a rounding error, because the
too-small result is often used to size an allocation. The sanitizer shows the exact
operation that overflowed:

```console
$ gcc -std=c23 -Wall -Wextra -fsanitize=undefined ovf.c -o ovf
$ ./ovf
ovf.c:6:9: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
next = -2147483648
```

The trap is thinking that a passing test means the code is safe. After its report,
this build printed a plausible-looking number and exited with status `0`, and a build
without the sanitizer prints the number with no report at all. The optimizer is free
to assume the overflow never happens, so the same source can behave differently at
`-O2`. Build tests with `-fsanitize=undefined -fno-sanitize-recover=all` so that an
overflow aborts, and guard real size calculations with `<stdckdint.h>`.
````
