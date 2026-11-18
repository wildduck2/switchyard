---
id: c23-type-features
title: "C23: constexpr, auto, typeof"
summary: Use C23's new type tools, constexpr constants checked at compile time, auto and typeof for deduced types, _BitInt for exact bit widths, and binary literals with digit separators.
minutes: 18
objectives:
  - Declare a typed compile-time constant with constexpr and know its overflow is caught at compile time
  - Deduce a variable's type with auto and reuse an existing type with typeof
  - Write a _BitInt of an exact width, and binary literals with digit separators
sources:
  - title: "cppreference: constexpr"
    url: https://en.cppreference.com/w/c/language/constexpr
  - title: "cppreference: _BitInt and bit-precise integer types"
    url: https://en.cppreference.com/w/c/language/arithmetic_types#Bit-precise_integer_types
  - title: "N3220 (C23 working draft): Constant expressions and type specifiers"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "cppreference: Integer constant (binary literals and separators)"
    url: https://en.cppreference.com/w/c/language/integer_constant
    kind: reference
    note: The grammar for 0b literals and the ' digit separator.
  - title: "GCC 15 release notes: C23 status"
    url: https://gcc.gnu.org/gcc-15/changes.html
    kind: docs
    note: Which C23 features GCC 15 implements, the ones this lesson uses.
---

C23 is the first revision in years to add real conveniences to the type system, the
kind other languages have had for a decade. You can now write a constant the compiler
computes and checks before the program runs, let the compiler infer a variable's type,
name a type by example, and declare an integer of exactly the width you need. This
lesson is a tour of those features, each shown doing one concrete job on a packet or a
mask.

## Binary literals and digit separators

Two small syntax wins first. A **binary literal** is written `0b` followed by bits, so
a bit mask reads as bits instead of a hex puzzle. A **digit separator**, a single
quote between digits, groups long numbers without changing their value. They work in
any integer literal, decimal, hex or binary:

```c
#include <stdio.h>

int main(void) {
    int flags = 0b1010'0001;             /* binary literal with a digit separator */
    int big   = 1'000'000;
    int mask  = 0xFF'FF;
    printf("flags=%d big=%d mask=%d\n", flags, big, mask);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra features.c -o features
$ ./features
flags=161 big=1000000 mask=65535
```

`0b1010'0001` is 161, and the separators are purely for your eyes: `1'000'000` is a
million, exactly as `1000000` would be. Use them where a number's structure matters,
a bit pattern, a large count, a grouped hex constant.

## constexpr: a constant the compiler computes

A `const` variable promises you will not change it, but it is still an ordinary
run-time value. **`constexpr`** goes further: the initializer is computed at compile
time, so the value is a true constant usable where the language demands one, and the
compiler checks it fits its type then and there. That last part turns a class of
run-time surprises into build errors:

```c
#include <stdio.h>

int main(void) {
    constexpr int HEADER = 12;           /* a typed compile-time constant */
    auto total = HEADER + 4;             /* type deduced from the initializer */
    printf("HEADER=%d total=%d\n", HEADER, total);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra features.c -o features
$ ./features
HEADER=12 total=16
```

Point a `constexpr` at a value that does not fit its type and the compiler stops you,
with the overflow caught before the program ever runs:

```c
constexpr unsigned char limit = 300;   /* 300 does not fit in an unsigned char */
```

```console
$ gcc -std=c23 -Wall -Wextra cxoverflow.c -o cx
cxoverflow.c: In function 'main':
cxoverflow.c:3:37: warning: unsigned conversion from 'int' to 'unsigned char' changes value from '300' to '44' [-Woverflow]
    3 |     constexpr unsigned char limit = 300;
      |                                     ^~~
cxoverflow.c:3:37: error: 'constexpr' initializer not representable in type of object
```

It is an `error`, not a warning: a `constexpr` whose value does not fit is a program
that does not build. Clang words it with the value spelled out:

```console
$ clang -std=c23 -Wall -Wextra cxoverflow.c -o cx
cxoverflow.c:3:37: error: constexpr initializer evaluates to 300 which is not exactly representable in type 'const unsigned char'
    3 |     constexpr unsigned char limit = 300;
      |                                     ^
```

That is the value of `constexpr` for named limits: a bad one fails the build rather
than wrapping silently at run time.

## auto and typeof: letting the compiler say the type

**`auto`** (reused from an old keyword for a new job in C23) declares a variable whose
type is deduced from its initializer, as you saw with `total` above. **`typeof`**
names the type of an expression, so you can declare another variable exactly like it
without writing the type out. Both are handy when a type is long or when you want a
second variable guaranteed to match the first:

```c
#include <stdio.h>

int main(void) {
    auto total = 12 + 4;                 /* int, deduced */
    typeof(total) copy = total;          /* same type as total */
    printf("copy=%d size=%d\n", copy, (int)sizeof(copy));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra deduce.c -o deduce
$ ./deduce
copy=16 size=4
```

`auto total = 12 + 4` makes `total` an `int` because that is the type of `12 + 4`, and
`typeof(total) copy` makes `copy` whatever `total` is. Use them to keep two
declarations in lockstep; overuse hides types that a reader needs, so prefer them
where the type is obvious or genuinely awkward to name.

## _BitInt and nullptr

Two more. **`_BitInt(N)`** is an integer of exactly `N` bits, no more, letting you
model a field that is, say, 3 or 12 bits wide without a bit-field struct. And
**`nullptr`** is C23's typed null constant, the one you will use in the pointers
module instead of the ambiguous `0` or `NULL`:

```c
#include <stdio.h>

int main(void) {
    unsigned _BitInt(3) small = 5;       /* exactly 3 bits: 0..7 */
    _BitInt(4) tiny = -8;                /* 4 bits signed: -8..7 */
    printf("small=%u tiny=%d bits=%d\n", (unsigned)small, (int)tiny, (int)sizeof(tiny));
    printf("nullptr == nullptr ? %d\n", nullptr == nullptr);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bitint.c -o bitint
$ ./bitint
small=5 tiny=-8 bits=1
nullptr == nullptr ? 1
```

`unsigned _BitInt(3)` holds 0 to 7 in exactly 3 value bits; `_BitInt(4)` is signed and
runs -8 to 7. They print through a cast to a normal type, since `printf` has no format
for a `_BitInt`. `nullptr` has its own type (`nullptr_t`) and is the modern spelling of
the null pointer constant; here it just shows it compiles and compares equal to
itself. The pointers module puts it to work.

## Check yourself

```quiz
id: constexpr-overflow
question: "`constexpr unsigned char limit = 300;`. What does the compiler do?"
options:
  - text: "It is a compile-time error: 300 is not representable as an `unsigned char`."
    correct: true
    why: A `constexpr` initializer that does not fit its type fails the build, not at run time.
  - text: "It builds, and `limit` holds 44 (300 wrapped)."
    why: A plain assignment would wrap, but `constexpr` requires the value to fit, so it is an error.
  - text: "It builds with a warning and `limit` is 255."
    why: There is no saturation; the non-representable `constexpr` is a hard error.
  - text: "It builds, and the overflow is caught when the program runs."
    why: A `constexpr` is evaluated at compile time, so the check happens then, not at run time.
explain: "`constexpr` checks the value fits at compile time, turning a silent run-time wrap into a build error."
```

```quiz
id: trace-binary-sep
question: "`int x = 0b1010'0001; printf(\"%d\\n\", x);`. What prints?"
options:
  - text: "161"
    correct: true
    why: "`0b10100001` is 128 + 32 + 1 = 161; the separator does not change the value."
  - text: "10100001"
    why: "`0b` makes it a binary literal, read in base 2, not a decimal 10100001."
  - text: "It does not compile; `'` is not allowed in a number."
    why: In C23 a single quote is a digit separator and is valid inside integer literals.
  - text: "101"
    why: "Every bit counts: 10100001 in binary is 161, not 101."
explain: "`0b` reads the digits as binary and the `'` is a visual separator, so the value is 161."
```

```quiz
id: bitint-width
question: "What range does `unsigned _BitInt(3)` hold?"
options:
  - text: "0 to 7"
    correct: true
    why: 3 unsigned bits represent 2^3 = 8 values, 0 through 7.
  - text: "0 to 255"
    why: That is 8 bits; `_BitInt(3)` has exactly 3.
  - text: "-4 to 3"
    why: That would be a signed 3-bit type; this one is unsigned.
  - text: "0 to 3"
    why: 3 bits give 8 values, not 4; the top is 7.
explain: "`_BitInt(N)` is exactly N bits. Unsigned, that is 0 to 2^N - 1."
```

## Build it yourself

```task
id: c23-mask
title: Build a flag byte with C23 syntax
goal: |
  In `~/lab/types-and-arithmetic/c23`, write `main.c` that sets `flags` from the
  binary literal `0b1010'0001`, sets `big` to `1'000'000` using digit separators,
  declares the base offset as a `constexpr int header = 12`, and prints the sum of
  `flags` and `header`, then `big`. It must print exactly:

  ```
  flags+header = 173
  big = 1000000
  ```

  Keep the binary literal and the `constexpr` in the source (the checks look for both).
hints:
  - "`0b1010'0001` is a binary literal with a digit separator; it equals 161."
  - "`constexpr int header = 12;` makes a compile-time constant you can add to `flags`."
folder: /home/learner/lab/types-and-arithmetic/c23
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/c23
  [ -f /home/learner/lab/types-and-arithmetic/c23/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/c23/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int flags = 160;
      int big = 999999;
      int header = 10;
      printf("flags+header = %d\n", flags + header);
      printf("big = %d\n", big);
      return 0;
  }
  C
checks:
  - name: the program prints the sum and the million
    run: cy-run /home/learner/lab/types-and-arithmetic/c23
    expect: |-
      flags+header = 173
      big = 1000000
  - name: the source uses a binary literal and a constexpr
    run: |
      cd /home/learner/lab/types-and-arithmetic/c23
      printf 'binary=%d constexpr=%d\n' "$(grep -cE '0b[01]' main.c)" "$(grep -c constexpr main.c)"
    expect: "binary=1 constexpr=1"
solution: |
  cd /home/learner/lab/types-and-arithmetic/c23
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int flags = 0b1010'0001;
      int big = 1'000'000;
      constexpr int header = 12;
      printf("flags+header = %d\n", flags + header);
      printf("big = %d\n", big);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A `constexpr` is not a drop-in for every `const`. It must be initialized by a constant
expression, so pointing one at a value computed at run time fails. And the overflow
check is strict, which surprises people who expect a warning:

```console
$ clang -std=c23 -Wall -Wextra cxoverflow.c -o cx
cxoverflow.c:3:37: error: constexpr initializer evaluates to 300 which is not exactly representable in type 'const unsigned char'
    3 |     constexpr unsigned char limit = 300;
      |                                     ^
```

Treat that as the feature working: if `limit` is meant to be an `unsigned char`, then
300 is a real bug, and `constexpr` found it at build time instead of letting it wrap to
44 at run time.
````
