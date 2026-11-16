---
id: signed-and-unsigned
title: Signed overflow and unsigned wrap
summary: Signed overflow is undefined behaviour the optimizer may assume never happens, while unsigned arithmetic wraps cleanly; check either kind safely with <stdckdint.h>.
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

Two integers add to a value too big for their type. What happens next depends on one
thing: whether the type is signed or unsigned. For unsigned, the answer is written
into the standard and is the same everywhere. For signed, there is no defined answer
at all, and that single fact shapes how C programs are optimized, miscompiled and
exploited. This lesson draws the line and gives you the C23 tool that stays on the
safe side of it.

## Unsigned wraps, and that is a promise

Unsigned arithmetic is modular. A type of N bits computes every result modulo 2^N, so
going past the top wraps to the bottom and going below zero wraps to the top. This is
defined, portable behaviour you can rely on:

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

This **wraparound** is useful on purpose: hash functions, ring buffers and sequence
numbers lean on it. The cost is that it is silent. Nothing warns you that a count
rolled over, so when a value should never exceed its range you still have to check.

## Signed overflow is undefined behaviour

A signed integer has no such rule. When a signed operation produces a value outside
the type's range, the result is **undefined behaviour**: the standard imposes no
requirement at all. The program may wrap, may trap, may produce a nonsense value, or
may be miscompiled around the assumption that the overflow never happened. You cannot
test your way to safety, because a debug build and an optimized build can differ.

The way to find it is a sanitizer. Compile with `-fsanitize=undefined`, the
**undefined-behaviour sanitizer** (UBSan), and the overflow is reported the moment it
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
ovf.c:5:9: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
next = -2147483648
```

UBSan named the file, line, the operation and the type. The program kept running here
and printed `-2147483648` (this build happened to wrap), but that value is not
guaranteed, which is the whole point. Add `-fno-sanitize-recover=all` and the program
aborts at the overflow instead of limping on, which is what you want in a test suite.

Why leave such a thing undefined? Because treating signed overflow as impossible lets
the optimizer assume `x + 1 > x` is always true, keep loop counters in registers, and
drop bounds it can prove redundant. That is a real speed win, paid for with a sharp
edge. The rule in one line: never let a signed computation overflow, and when you are
not sure it cannot, check first.

## Checking first with <stdckdint.h>

C23 adds **`<stdckdint.h>`**, three type-generic macros that do the arithmetic and
tell you whether it overflowed, in one step and with no undefined behaviour:
`ckd_add`, `ckd_sub` and `ckd_mul`. Each takes the address of a result variable and
two operands, stores the (wrapped) result, and returns `true` when the true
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

The `&sum` passes the variable's address so the macro can write the result into it;
you will meet addresses properly in the pointers module, but here it just means
"where to put the answer". The return value is the signal: `overflow=1` means you must
not trust `sum`. Notice the third case, `16 * 16`, overflows a `uint8_t` even though
unsigned multiplication is defined to wrap: `ckd_mul` reports the overflow against the
*result type*, so it catches a wrap you did not intend. This is the clean way to size
a buffer or add up lengths: compute into a wide type, or check the operation, before
anything can go wrong.

## Check yourself

```quiz
id: unsigned-underflow
question: "`unsigned x = 0; x = x - 1;`. What is `x`, and is it defined?"
options:
  - text: "4294967295, and it is fully defined."
    correct: true
    why: Unsigned arithmetic wraps modulo 2^32, so 0 - 1 is UINT_MAX, a defined result.
  - text: "-1, printed as a signed value."
    why: An unsigned variable has no negative values; 0 - 1 wraps to the top of its range.
  - text: "It is undefined behaviour."
    why: Only signed overflow is undefined. Unsigned wraparound is specified.
  - text: "0, because it cannot go below zero."
    why: It does not saturate at zero; it wraps to the maximum.
explain: "Unsigned types are modular. `0 - 1` is `2^32 - 1`, defined and portable."
```

```quiz
id: trace-signed-overflow
question: "`int x = INT_MAX; int y = x + 1;`. Built without a sanitizer, what is guaranteed about `y`?"
options:
  - text: "Nothing: the addition is undefined behaviour, so no value is guaranteed."
    correct: true
    why: Signed overflow is undefined; the program may wrap, trap, or be optimized on the assumption it never happens.
  - text: "`y` is INT_MIN, because the bits wrap around."
    why: It may come out that way, but it is not guaranteed; relying on it is relying on undefined behaviour.
  - text: "`y` is INT_MAX, because the value cannot grow."
    why: There is no saturation rule; the behaviour is simply undefined.
  - text: "The program always crashes."
    why: Only a sanitizer makes it crash reliably; a plain build may silently misbehave.
explain: "Undefined means no guarantee at all. Use UBSan to catch it, or `<stdckdint.h>` to avoid it."
```

```quiz
id: ckd-return
question: What does `ckd_mul(&r, a, b)` return, and what is in `r` afterward?
options:
  - text: "`true` when the product did not fit the result type; `r` holds the wrapped result either way."
    correct: true
    why: The return value flags overflow; the result is always stored, wrapped if it overflowed.
  - text: "The product, with `r` unused."
    why: It returns a `bool` overflow flag; the product goes into `r`.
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
  - "Pass the address of your result variable as the first argument; the two factors follow."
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
A size computation that overflows is a security bug, not a rounding error, because
the too-small result is often used to size an allocation. The sanitizer shows the
exact operation:

```console
$ gcc -std=c23 -Wall -Wextra -fsanitize=undefined ovf.c -o ovf
$ ./ovf
ovf.c:5:9: runtime error: signed integer overflow: 2147483647 + 1 cannot be represented in type 'int'
```

The trap is thinking a test pass means the code is safe. Without the sanitizer, the
overflowing build above printed a plausible-looking number and exited `0`. The
optimizer is free to assume the overflow never happens, so the same source can behave
differently at `-O2`. Build tests with `-fsanitize=undefined -fno-sanitize-recover=all`
so an overflow aborts, and guard real size math with `<stdckdint.h>`.
````
