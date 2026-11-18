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
overflow is undefined: if `x + 100` does not fit in an `int`, the program has no defined
meaning. Unsigned arithmetic is different, defined to wrap modulo `2^N`, which is why
counters and hashes use unsigned types. For signed types the optimizer draws a powerful
conclusion from "overflow is undefined": it may assume overflow *never happens*, and
rewrite your code using ordinary algebra that is only valid if that is true. When your code
was trying to *detect* the overflow, the optimizer deletes the detection.

## The check that deletes itself

A tempting way to ask "would adding 100 to `x` overflow?" is to add it and see if the
result got smaller:

```c
int would_overflow(int x) {
    return x + 100 < x;   // if adding 100 made it smaller, it must have wrapped
}
```

On a wrapping machine that reasoning is sound: `INT_MAX + 100` wraps to a negative number,
which is less than `x`. But the compiler does not reason about a wrapping machine. It
reasons about the abstract machine, where signed overflow cannot happen, so `x + 100` is
always greater than `x`, so `x + 100 < x` is always false. Watch it decide that. `cy-asm`
compiles at `-O2`:

```console
$ cy-asm ovf.c
would_overflow:                         # @would_overflow
	xor	eax, eax
	ret
```

`xor eax, eax` sets the return value to `0` and returns. There is no `add`, no `cmp`: the
entire body collapsed to `return 0`. The optimizer proved the condition can never be true,
assuming no overflow, and the overflow check is exactly the case where that assumption is
false. The check was written to catch overflow and the optimizer removed it *because* of
overflow.

You can watch the behavior change with the optimization level. Here is the same function
called on `INT_MAX - 10` (which does overflow) and on `5` (which does not), built with
Clang:

```console
$ clang -std=c23 -O0 ovf.c -o ovf && ./ovf
1
0
$ clang -std=c23 -O2 ovf.c -o ovf && ./ovf
0
0
```

At `-O0` Clang emits the literal arithmetic, the value wraps, and the check "works" by
accident, returning `1` for the overflowing case. At `-O2` the same source returns `0`:
the check is gone. A program that passed its own test at `-O0` ships broken at `-O2`.

## Name it with UBSan

Do not guess whether a program overflows. Ask. UBSan instruments every signed operation
and names the overflow with the operands that caused it:

```console
$ gcc -std=c23 -fsanitize=undefined -fno-sanitize-recover=all ovf.c -o ovf && ./ovf
ovf.c:2:38: runtime error: signed integer overflow: 2147483637 + 100 cannot be represented in type 'int'
```

It points at `x + 100`, prints the actual values (`2147483637 + 100`), and says the result
does not fit in `int`. That is the bug, named: the addition itself is undefined, so no
check phrased in terms of its result can be trusted.

## Writing a check that survives

The fix is to never compute the overflowing value. Ask the question *before* the addition,
in a form that stays inside the representable range:

```c
#include <limits.h>
int would_overflow(int x) {
    return x > INT_MAX - 100;   // INT_MAX - 100 cannot overflow
}
```

`INT_MAX - 100` is a subtraction that always fits, and comparing `x` against it is a plain
comparison with no overflow anywhere. The optimizer has nothing to delete, and the compare
is right there in the assembly:

```console
$ cy-asm ovffix.c
would_overflow:                         # @would_overflow
	xor	eax, eax
	cmp	edi, 2147483548
	setge	al
	ret
```

`cmp edi, 2147483548` (that is `INT_MAX - 100 = 2147483547`, and `setge` turns "greater or
equal" into `0` or `1`; the compare uses `2147483548` with `setge` meaning the same thing).
The comparison survived, and the function now returns `1` for the overflowing input at both
`-O0` and `-O2`.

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
    why: "`x` is a runtime argument; the folding comes from the no-overflow assumption, not constant evaluation."
  - text: "`int` comparison always returns 0 for an addition on the left side."
    why: That is not a rule; the specific fold here follows from signed overflow being undefined.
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
  - text: "-O0 is wrong and -O2 is right; the overflow check is simply buggy logic."
    why: Both are permitted outputs of an undefined program; the real fix is to remove the UB, not to pick a level.
  - text: Clang has a code-generation bug at one of the two levels.
    why: Neither is a bug; the source is undefined, so the compiler may produce either answer.
  - text: "The answer depends on whether `x` is negative."
    why: "`x` is the same INT_MAX - 10 in both runs; only the optimization level changed, which is the tell for UB."
explain: "Same input, same source, different answer by optimization level: that is undefined behavior being exploited. The fix is to phrase the check without computing the overflowing value."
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
  - "Compare `x` against `INT_MAX - 100` (from `<limits.h>`); that subtraction always fits."
  - "Check with `cy-test`; `cy-asm ovf.c` should now show a `cmp`, not just `xor eax, eax`."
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
A loop with a signed counter and a bound the optimizer can prove is never reached can be
turned into an infinite loop, because "the counter never overflows" means "the counter
keeps growing past `INT_MAX`", which the hardware cannot do. The honest statement of the
danger is that an overflow check removed at `-O2` is indistinguishable, in the binary, from
one you never wrote. UBSan is how you tell: build the suspect program with
`-fsanitize=undefined` and run your tests. If it prints

```console
runtime error: signed integer overflow: ... cannot be represented in type 'int'
```

the arithmetic is undefined, and no amount of `< x` or `> x` comparison after the fact will
save it. Phrase the check before the operation, or use the checked-arithmetic builtins.
````
