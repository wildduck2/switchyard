---
id: signed-overflow-ub
title: Signed overflow at -O2
summary: "Signed overflow is undefined, so the optimizer assumes it never happens. That assumption deletes the overflow check you wrote to catch it. See the check vanish in the assembly, name it with UBSan, and write one that survives -O2."
minutes: 18
objectives:
  - Explain why the optimizer may assume signed arithmetic never overflows
  - See an overflow check compiled to a constant, and name the overflow with UBSan
  - Write a check in terms the optimizer cannot delete, or compile with -fwrapv
sources:
  - title: "N3220: integer overflow is undefined (6.5, J.2)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "GCC: optimize options (-fwrapv, -fstrict-overflow)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "Clang UndefinedBehaviorSanitizer"
    url: https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
resources:
  - title: "cppreference: arithmetic operators and overflow"
    url: https://en.cppreference.com/w/c/language/operator_arithmetic
    kind: reference
    note: Where the standard makes unsigned wrap defined and signed overflow undefined.
---

This is the module's centerpiece, because it is the undefined behavior people trip over
most and the one where the optimizer's logic is clearest. The standard says signed integer
overflow is undefined. If `x + 100` does not fit in an `int`, the program has no defined
meaning. Unsigned arithmetic is different, defined to wrap modulo `2^N`, which is why
counters and hashes use unsigned types. For signed types the optimizer draws a powerful
conclusion from "overflow is undefined". It may assume overflow never happens, and
rewrite your code using ordinary algebra that is only valid if that is true. When your
code was trying to detect the overflow, the optimizer deletes the detection.

## The check that deletes itself

A tempting way to ask "would adding 100 to `x` overflow?" is to add it and see if the
result got smaller. In `ovf.c`:

```c
int would_overflow(int x) {
    return x + 100 < x;   // if adding 100 made it smaller, it must have wrapped
}
```

On a wrapping machine that reasoning is sound, because `INT_MAX + 100` wraps to a negative
number, which is less than `x`. But the compiler does not reason about a wrapping machine.
It reasons about the abstract machine, where signed overflow cannot happen, so `x + 100`
is always greater than `x`, so `x + 100 < x` is always false. Watch it decide that.
`cy-asm` compiles at `-O2`:

```console
$ cy-asm ovf.c
would_overflow:                         # @would_overflow
# %bb.0:
	xor	eax, eax
	ret
```

`xor eax, eax` sets the return value to `0` and returns. There is no `add` and no `cmp`,
because the entire body collapsed to `return 0`. The optimizer proved the condition can
never be true, assuming no overflow, and the overflow check is exactly the case where that
assumption is false. The check was written to catch overflow and the optimizer removed it
because of overflow.

You can watch the behavior change with the optimization level. `run.c` calls the same
function on `INT_MAX - 10`, which does overflow, and on `5`, which does not:

```c
#include <limits.h>
#include <stdio.h>

int would_overflow(int x);

int main(void) {
    printf("%d\n", would_overflow(INT_MAX - 10));
    printf("%d\n", would_overflow(5));
    return 0;
}
```

Built with Clang and linked with `ovf.c`:

```console
$ clang -std=c23 -O0 run.c ovf.c -o ovf && ./ovf
1
0
$ clang -std=c23 -O2 run.c ovf.c -o ovf && ./ovf
0
0
```

At `-O0` Clang emits the literal arithmetic, the value wraps, and the check "works" by
accident, returning `1` for the overflowing case. At `-O2` the same source returns `0`,
because the check is gone. A program that passed its own test at `-O0` ships broken at
`-O2`. An x86-64 build and an Arm build print the same four lines.

## Name it with UBSan

Do not guess whether a program overflows. Ask. UBSan instruments every signed operation
and names the overflow with the operands that caused it:

```console
$ gcc -std=c23 -fsanitize=undefined -fno-sanitize-recover=all run.c ovf.c -o ovf && ./ovf
ovf.c:2:14: runtime error: signed integer overflow: 2147483637 + 100 cannot be represented in type 'int'
```

Line 2, column 14 is the `+` in `x + 100`. UBSan prints the actual values,
`2147483637 + 100`, and says the result does not fit in `int`. That is the bug, named.
The addition itself is undefined, so no check phrased in terms of its result can be
trusted.

## Writing a check that survives

The fix is to never compute the overflowing value. Ask the question before the addition,
in a form that stays inside the representable range, as `ovffix.c` does:

```c
#include <limits.h>
int would_overflow(int x) {
    return x > INT_MAX - 100;   // INT_MAX - 100 cannot overflow
}
```

`INT_MAX - 100` is a subtraction of constants that always fits, and comparing `x` against
it is a plain comparison with no overflow anywhere. The optimizer has nothing to delete,
and the compare is right there in the assembly:

```console
$ cy-asm ovffix.c
would_overflow:                         # @would_overflow
# %bb.0:
	xor	eax, eax
	cmp	edi, 2147483548
	setge	al
	ret
```

`INT_MAX - 100` is `2147483547`, and `x > 2147483547` is the same test as
`x >= 2147483548`, so the compiler compares against `2147483548` and `setge`, "set if
greater or equal", turns the result into `1` or `0`. The comparison survived. Build
`run.c` with `ovffix.c` instead and it prints `1` then `0` at both `-O0` and `-O2`.

For code you cannot rewrite, GCC and Clang offer `-fwrapv`, a flag that makes signed
overflow defined to wrap, like unsigned. It turns the undefined assumption off, so the
original `x + 100 < x` works again, at the cost of the optimizations the no-overflow
assumption enables (some loop analyses rely on it). The better tool for new code is
`__builtin_add_overflow` and the C23 `<stdckdint.h>` checked-arithmetic macros, which
compute the result and tell you whether it overflowed, all defined. The secure-coding
module uses them. Here the lesson is the reasoning: a check written in terms of an
operation's overflow is deleted by the assumption that the operation does not overflow.

```quiz
id: why-deleted
question: Why does the optimizer compile `return x + 100 < x;` to `return 0;` at -O2?
options:
  - text: Signed overflow is undefined, so the optimizer assumes x + 100 never wraps, making it always greater than x.
    correct: true
    why: Under the no-overflow assumption the comparison is provably false, so the body folds to a constant 0.
  - text: The compiler evaluates x + 100 at compile time because 100 is a constant.
    why: "`x` is a runtime argument, and the folding comes from the no-overflow assumption, not constant evaluation."
  - text: "`int` comparison always returns 0 for an addition on the left side."
    why: That is not a rule. The fold here follows from signed overflow being undefined.
  - text: "-O2 removes all comparisons against the same variable."
    why: The optimizer removes it only because it can prove the result, which it can only do by assuming no overflow.
explain: The standard makes signed overflow undefined, so the optimizer assumes x + 100 > x always holds. That makes the check provably false, and it folds to a constant 0.
```

```quiz
id: trace-overflow-levels
question: "`would_overflow` is `return x + 100 < x;`. Built with Clang, it prints `1` for `INT_MAX - 10` at -O0 but `0` at -O2. What does that tell you?"
options:
  - text: The program executes undefined behavior, so the optimizer is free to compute a different result at -O2.
    correct: true
    why: A result that changes with the optimization level for the same input is the signature of UB being exploited.
  - text: "-O0 is wrong and -O2 is right, and the overflow check is buggy logic."
    why: Both are permitted outputs of an undefined program. The real fix is to remove the UB, not to pick a level.
  - text: Clang has a code-generation bug at one of the two levels.
    why: Neither is a bug. The source is undefined, so the compiler may produce either answer.
  - text: "The answer depends on whether `x` is negative."
    why: "`x` is the same INT_MAX - 10 in both runs, and only the optimization level changed, which is the tell for UB."
explain: "Same input, same source, and a different answer by optimization level, which is undefined behavior being exploited. The fix is to phrase the check without computing the overflowing value."
```

## Fix the check yourself

```task
id: fix-overflow-check
title: Write an overflow check the optimizer keeps
goal: |
  In `~/lab/undefined-behavior-and-the-optimizer/ovf`, `ovf.c` detects overflow
  with `x + 100 < x`, which is undefined and which `-O2` deletes. `cy-test` builds
  under UBSan, so the buggy version reports a signed-overflow runtime error. Rewrite
  `would_overflow(x)` to return `1` when `x + 100` would overflow an `int` and `0`
  otherwise, without ever computing the overflowing sum.
hints:
  - "Compare `x` against `INT_MAX - 100`, from `<limits.h>`, because that subtraction always fits."
  - "Check with `cy-test`, and `cy-asm ovf.c` should now show a `cmp`, not only `xor eax, eax`."
folder: /home/learner/lab/undefined-behavior-and-the-optimizer/ovf
setup: |
  @include shared/mkproject.sh
  mkproject ovf 'int would_overflow(int x);' \
    'int would_overflow(int x){ return x + 100 < x; }'
checks:
  - name: the check is correct under UBSan
    run: |
      cy-test /home/learner/lab/undefined-behavior-and-the-optimizer/ovf <<'C'
      #include <cy/assert.h>
      #include <limits.h>
      #include "ovf.h"
      CY_TEST(detects){ CY_ASSERT_EQ(would_overflow(INT_MAX - 10), 1); CY_ASSERT_EQ(would_overflow(5), 0); CY_ASSERT_EQ(would_overflow(INT_MAX - 100), 0); }
      C
    expect: ok
  - name: the comparison survives at -O2
    run: cy-asm /home/learner/lab/undefined-behavior-and-the-optimizer/ovf/ovf.c | grep -qE '\bcmp\b' && echo kept || echo deleted
    expect: kept
solution: |
  cd /home/learner/lab/undefined-behavior-and-the-optimizer/ovf
  cat > ovf.c <<'C'
  #include "ovf.h"
  #include <limits.h>

  int would_overflow(int x) {
      return x > INT_MAX - 100;
  }
  C
  cy-asm ovf.c
```

````mistakes
The same assumption attacks loops, and there the symptom is worse than a wrong answer.
`doubling.c` counts how many times a signed `int` can double before it wraps negative:

```c
#include <stdio.h>

int main(void) {
    int steps = 0;
    for (int i = 1; i > 0; i *= 2)   // stops when i wraps negative, or does it?
        steps++;
    printf("%d steps\n", steps);
    return 0;
}
```

```console
$ gcc -std=c23 -O0 doubling.c -o doubling && ./doubling
31 steps
$ gcc -std=c23 -O2 doubling.c -o doubling && timeout 2 ./doubling; echo "exit $?"
exit 124
$ clang -std=c23 -O2 doubling.c -o doubling && ./doubling; echo "exit $?"
exit 1
$ cy-asm doubling.c
main:                                   # @main
# %bb.0:
```

At `-O0` the doubling wraps on the 31st step and the loop stops. At `-O2` the compilers
reason that `i` starts positive and doubling a positive `int` cannot overflow, so `i > 0`
is always true and the loop never ends. A loop with no output or other side effects that
never ends is itself undefined, so they are free to do anything with it. GCC kept only the
endless jump, deleted the `printf`, and `timeout` stopped it after 2 seconds, which is
what exit status 124 means. Clang went further and emitted a `main` with no instructions
at all, not even a `ret`, so the program ran off the end of `main` into whatever code
followed. That gave exit status 1 on this Arm host and 232 on an x86-64 build, two
answers for one source. UBSan names the operation that started it:

```console
$ gcc -std=c23 -fsanitize=undefined -fno-sanitize-recover=all doubling.c -o doubling && ./doubling
doubling.c:5:30: runtime error: signed integer overflow: 1073741824 * 2 cannot be represented in type 'int'
```

An overflow check removed at `-O2` is indistinguishable, in the binary, from one you never
wrote, and UBSan is how you tell. Build the suspect program with `-fsanitize=undefined` and
run your tests. Phrase the check before the operation, as `ovffix.c` does, or let C23 do
it. `<stdckdint.h>` provides `ckd_add`, `ckd_sub` and `ckd_mul`, which compute the
mathematically exact result, store it wrapped into the result object, and return `true`
when it did not fit. In `ckd.c`:

```c
#include <limits.h>
#include <stdckdint.h>
#include <stdio.h>

int main(void) {
    int sum;
    bool wrapped = ckd_add(&sum, INT_MAX - 10, 100);
    printf("wrapped=%d sum=%d\n", wrapped, sum);
    wrapped = ckd_add(&sum, 5, 100);
    printf("wrapped=%d sum=%d\n", wrapped, sum);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra ckd.c -o ckd && ./ckd
wrapped=1 sum=-2147483559
wrapped=0 sum=105
```
````
