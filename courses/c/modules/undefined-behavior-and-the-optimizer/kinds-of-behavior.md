---
id: kinds-of-behavior
title: Undefined, unspecified, implementation-defined
summary: "Three phrases from the standard look alike and are not. Unspecified and implementation-defined behavior are portability questions, and only undefined behavior lets the compiler do anything, and it is the one that bites."
minutes: 15
objectives:
  - Tell undefined, unspecified and implementation-defined behavior apart
  - Explain why only undefined behavior is dangerous
  - Name a program's undefined behavior at runtime with UBSan
sources:
  - title: "N3220: behavior, definitions of terms (3.4)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: undefined behavior"
    url: https://en.cppreference.com/w/c/language/behavior
  - title: "Clang UndefinedBehaviorSanitizer"
    url: https://clang.llvm.org/docs/UndefinedBehaviorSanitizer.html
resources:
  - title: "cppreference: order of evaluation"
    url: https://en.cppreference.com/w/c/language/eval_order
    kind: reference
    note: Which subexpressions are sequenced, and which are left unspecified.
---

The last lesson said the as-if rule allows the compiler to do anything that preserves
observable behavior. That raises a sharp question. What happens when your program does
something the standard has no single answer for? The standard has three different
answers, with three names that beginners blur together and that mean very different
things. Getting
them straight is the difference between a program that is merely non-portable and one the
optimizer is allowed to turn into anything at all. Only one of the three is a bug in the
sense this module cares about.

## The three phrases

N3220 defines each one. Read them as a spectrum from "defined but varies" to "no
constraints at all":

- *Implementation-defined behavior* leaves a choice to the compiler and requires it to
  document the choice. The behavior is defined, and you look it up. Examples are the
  size of `int`, or whether `char` is signed.
- *Unspecified behavior* gives two or more possibilities and does not require the
  compiler to document them or even to be consistent. The program is still valid, and
  each run produces one of the allowed outcomes. An example is the order in which a
  function's arguments are evaluated.
- *Undefined behavior*, UB, imposes no requirements whatsoever. A program that executes
  UB has no defined meaning, so the compiler may do anything, including what you hoped
  and including deleting the code around it. Examples are signed integer overflow,
  reading an uninitialized object, and dereferencing a null pointer.

The trap is that all three can "work" when you try them. The distinction is what the
compiler is allowed to assume, and the optimizer assumes the most from UB.

## Implementation-defined: defined, just not portable

`impl.c` reads choices the compiler made and had to document:

```c
#include <stdio.h>
#include <limits.h>

int main(void) {
    printf("sizeof(int)=%zu CHAR_BIT=%d\n", sizeof(int), CHAR_BIT);
    printf("-1 >> 1 = %d\n", -1 >> 1);        // implementation-defined
    char c = (char)200;                        // implementation-defined: is char signed?
    printf("char 200 = %d\n", c);
    return 0;
}
```

```console
$ gcc -std=c23 impl.c -o impl && ./impl
sizeof(int)=4 CHAR_BIT=8
-1 >> 1 = -1
char 200 = -56
```

Every line here is defined. This is an x86-64 build, like the rest of the module's
captures. There `int` is 4 bytes, a `char` is signed, so `200` wraps to `-56`, and
right-shifting a negative number keeps the sign bit. A different compiler or CPU may
choose differently, and both are correct. Build the same file on an Arm host and the
last line reads `char 200 = 200`, because Arm's Linux ABI makes plain `char` unsigned.
This is a portability concern, not a bug. The code has a meaning, and you can discover
it.

## Unspecified: valid, but do not count on it

Now evaluation order. The standard does not fix the order in which a function's arguments
are evaluated, and it does not have to tell you which it picked. In `order.c`:

```c
#include <stdio.h>

static int next_id(void) {
    static int counter = 0;
    return ++counter;   // returns 1 on the first call, 2 on the second
}

int main(void) {
    printf("first=%d second=%d\n", next_id(), next_id());
    return 0;
}
```

Both compilers are correct, and on x86-64 they disagree:

```console
$ gcc -std=c23 order.c -o order && ./order
first=2 second=1
$ clang -std=c23 order.c -o order && ./order
first=1 second=2
```

GCC evaluated the second argument first, and Clang evaluated the first argument first.
On an Arm host both print `first=1 second=2`, so the same GCC changes its mind with the
target. Nothing is wrong with either program. Unspecified behavior means the standard
allows both, so code that depends on the order is fragile but not undefined. The program
still has a meaning on each run.

## Undefined: the compiler owes you nothing

The third kind is different in degree and in kind. Shifting a `1` into the sign bit of a
signed `int` is undefined, as `shift.c` does:

```c
#include <stdio.h>
int main(void) {
    int flag = 1 << 31;     // UB: the result is not representable in int
    printf("%d\n", flag);
    return 0;
}
```

It may print something, or it may not. Because the behavior is undefined, the compiler
is entitled to assume it never happens, and to generate code accordingly. The way to
catch it is to ask at runtime. *UBSan*, the UndefinedBehaviorSanitizer you met with
ASan, is built for exactly this. Compile with `-fsanitize=undefined` and it names the UB
where it occurs. Add `-fno-sanitize-recover=all` so the program stops at the first one:

```console
$ gcc -std=c23 -fsanitize=undefined -fno-sanitize-recover=all shift.c -o shift && ./shift
shift.c:3:18: runtime error: left shift of 1 by 31 places cannot be represented in type 'int'
```

That one line is the module in miniature. UBSan watched the abstract machine, found an
operation with no defined result, and named it with a file and line. The fix is to do
the shift in an unsigned type, where the bit pattern is fully defined, `1u << 31`.
Implementation-defined and unspecified behavior never earn a report like this, because
they are not bugs. UB does, because it is.

```quiz
id: which-kind
question: A program's output depends on the order its function arguments are evaluated. Which kind of behavior is that, and is the program valid?
options:
  - text: Unspecified behavior, so the program is valid but its output is not guaranteed.
    correct: true
    why: The standard allows either order and need not document the choice, so the program is valid but order-dependent.
  - text: Undefined behavior, so the compiler may do anything.
    why: Argument evaluation order is unspecified, not undefined, and the program has a defined meaning on each run.
  - text: Implementation-defined behavior, so the compiler must document the order.
    why: The compiler is not required to document or be consistent about argument order, which makes it unspecified.
  - text: A constraint violation the compiler must reject.
    why: It is not a diagnosable error. Both orders are permitted, so nothing is rejected.
explain: "Evaluation order of arguments is unspecified. The standard permits either and documents nothing, so the program is valid, and relying on a particular order is fragile."
```

```quiz
id: trace-shift-ub
question: "What can you rely on from `int flag = 1 << 31;` on this target?"
options:
  - text: Nothing. It is undefined behavior, so the compiler may assume it never happens and generate any code.
    correct: true
    why: Shifting into the sign bit of a signed int is UB, so no outcome is guaranteed and the optimizer may exploit it.
  - text: "It reliably produces INT_MIN, since that is the bit pattern."
    why: The bit pattern is suggestive, but the behavior is undefined, so no value is guaranteed by the standard.
  - text: "It is implementation-defined, so the compiler documents the result."
    why: Signed overflow through a shift is undefined, not implementation-defined, so nothing is documented or promised.
  - text: "It wraps like unsigned arithmetic."
    why: Only unsigned types are defined to wrap, and the same shift in a signed type is UB. Use 1u << 31.
explain: A signed left shift into the sign bit is undefined. UBSan names it at runtime, and the fix is to shift in an unsigned type where the result is fully defined.
```

## Name the bug yourself

```task
id: fix-shift-ub
title: Make UBSan clean by naming the bug
goal: |
  In `~/lab/undefined-behavior-and-the-optimizer/mask`, `main.c` builds a 32-bit
  mask with `1 << 31`, which is undefined. The project's `cflags` file turns on
  `-fsanitize=undefined -fno-sanitize-recover=all`, so `cy-run` aborts on the UB
  instead of printing. Fix the shift so the program is defined and prints:

  ```
  2147483648
  ```
hints:
  - "The shift overflows a signed `int`. Do it in an unsigned type instead."
  - "`1u << 31`, or a shift in a `uint32_t`, makes the high bit defined, and the value printed is 2147483648."
folder: /home/learner/lab/undefined-behavior-and-the-optimizer/mask
setup: |
  dir=/home/learner/lab/undefined-behavior-and-the-optimizer/mask
  mkdir -p "$dir"
  printf -- '-fsanitize=undefined -fno-sanitize-recover=all\n' > "$dir/cflags"
  [ -f "$dir/main.c" ] && exit 0
  cat > "$dir/main.c" <<'C'
  #include <stdio.h>
  #include <stdint.h>

  int main(void) {
      uint32_t mask = 1 << 31;    /* UB: shift into the sign bit of int */
      printf("%u\n", mask);
      return 0;
  }
  C
checks:
  - name: the mask is right and UBSan is clean
    run: cy-run /home/learner/lab/undefined-behavior-and-the-optimizer/mask
    expect: "2147483648"
solution: |
  cd /home/learner/lab/undefined-behavior-and-the-optimizer/mask
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdint.h>

  int main(void) {
      uint32_t mask = 1u << 31;   /* unsigned shift is fully defined */
      printf("%u\n", mask);
      return 0;
  }
  C
  cy-run .
```

````mistakes
It is tempting to lump the three together as "stuff that varies between compilers". They
do not vary the same way. Implementation-defined and unspecified behavior stay inside the
language: the program means *something*, and the worst case is a different-but-valid
result. Undefined behavior leaves the language entirely. The compiler plans its output on
the assumption that UB never happens, so a single UB operation can change code far from
it, including a check you wrote right next to it. That is why UBSan exists and why there is
no sanitizer for "implementation-defined behavior": there is nothing to catch. When a
program behaves differently at `-O2` than at `-O0`, the first question is always whether it
executes UB, because that is the only one of the three the optimizer is allowed to weaponize.
````
