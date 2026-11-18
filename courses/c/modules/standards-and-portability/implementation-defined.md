---
id: implementation-defined
title: "Implementation-defined behavior"
summary: "Where compilers and C libraries legitimately differ: the signedness of char, the sizes of types, argument evaluation order, and library output. See each difference, then write code that does not depend on it."
minutes: 20
objectives:
  - Find a real implementation-defined choice and show it differing between two builds
  - Tell implementation-defined, unspecified and library-specific differences apart in practice
  - Guard or remove a portability assumption with fixed-width types, unsigned char and static_assert
sources:
  - title: "N3220: J.3 implementation-defined behavior"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "GCC: Options controlling C dialect (-funsigned-char)"
    url: https://gcc.gnu.org/onlinedocs/gcc/C-Dialect-Options.html
  - title: "musl: functional differences from glibc"
    url: https://wiki.musl-libc.org/functional-differences-from-glibc.html
resources:
  - title: "cppreference: Fixed width integer types"
    url: https://en.cppreference.com/w/c/types/integer
    kind: reference
    note: The exact-width types that remove the guessing about int and long.
  - title: "Clang: Cross-compilation"
    url: https://clang.llvm.org/docs/CrossCompilation.html
    kind: docs
    note: How the target triple selects the sizes and the char signedness.
---

A program can be perfectly legal C and still do different things on two machines. The
standard allows that on purpose: it leaves some choices to the **implementation**, the
compiler together with the library and the target it builds for. Your job is not to
memorize the choices. It is to know where they are, to look at them when they matter,
and to write code that does not care. The earlier lesson on kinds of behavior drew the
line between this and undefined behavior; here you watch it happen.

## What is left open

Annex J.3 of N3220 lists the implementation-defined behaviors, grouped by topic. The
groups that bite in everyday code are Characters (J.3.5), Integers (J.3.6), Floating-point
(J.3.7), Structures, unions, enumerations and bit-fields (J.3.10), and Library functions
(J.3.13). An implementation must document each choice (3.5.1), so none of them is a
mystery: the documentation exists, it is just different per compiler and per target.

Three things get confused with it, because they look alike from a user's chair:

- **Implementation-defined**: the choice is documented. Plain `char` signedness, the
  result of `-8 >> 1`, what `malloc(0)` returns.
- **Unspecified**: several results are allowed and nothing needs to be documented or
  consistent. The order in which function arguments are evaluated.
- **Library-specific**: not in the standard at all, such as the exact digits `rand()`
  produces. The standard only fixes that the same seed repeats the same sequence.

## Types differ by target

The same C source means different sizes on different machines. Clang can report a
target's parameters without building anything: `--target` picks the machine and `-dM -E`
prints the predefined macros that describe it.

```console
$ clang --target=aarch64-linux-gnu -dM -E -x c /dev/null | grep -E '__CHAR_UNSIGNED__|__SIZEOF_LONG__'
#define __CHAR_UNSIGNED__ 1
#define __SIZEOF_LONG__ 8
```

Reading `__SIZEOF_LONG__`, `__SIZEOF_POINTER__`, `__SIZEOF_LONG_DOUBLE__` and
`__CHAR_UNSIGNED__` for four targets gives this table:

```text
x86_64-linux-gnu   long=8 pointer=8 long double=16 char=signed
aarch64-linux-gnu  long=8 pointer=8 long double=16 char=unsigned
riscv64-linux-gnu  long=8 pointer=8 long double=16 char=unsigned
i686-linux-gnu     long=4 pointer=4 long double=12 char=signed
```

Two lines of that table are traps. The 32-bit target has a 4-byte `long`, so code that
stores a pointer or a file size in a `long` truncates there. And plain `char` is signed on
x86 and unsigned on 64-bit Arm and RISC-V. The first loses data loudly enough to find.
The second changes the meaning of comparisons and array indexes silently.

## char: signed on one machine, unsigned on another

N3220 5.2.5.3.2p4 says `CHAR_MIN` is either `SCHAR_MIN` or `0`, and J.3.5 item 5 lists
the choice. You can flip it on one machine with a flag and see the difference:

```c
#include <stdio.h>
#include <limits.h>

int main(void) {
    char c = (char)200;
    printf("CHAR_MIN=%d CHAR_MAX=%d\n", CHAR_MIN, CHAR_MAX);
    printf("(char)200 = %d\n", c);
    printf("-1 >> 1 = %d\n", -1 >> 1);
    printf("sizeof long=%zu long double=%zu\n", sizeof(long), sizeof(long double));
    return 0;
}
```

```console
$ gcc -std=c23 ch.c -o ch && ./ch
CHAR_MIN=-128 CHAR_MAX=127
(char)200 = -56
-1 >> 1 = -1
sizeof long=8 long double=16
$ gcc -std=c23 -funsigned-char ch.c -o ch && ./ch
CHAR_MIN=0 CHAR_MAX=255
(char)200 = 200
-1 >> 1 = -1
sizeof long=8 long double=16
```

One compiler flag changed `CHAR_MIN`, `CHAR_MAX` and what a `char` holds. Clang accepts the
same flag. Everything else in the output stayed put, because the right shift of a negative
number is a different choice and both builds made it the same way. A `char` that holds
text is safe either way. A `char` used as a small number is not, and the compiler
points at the most common way that goes wrong:

```console
$ gcc -std=c23 -Wall -Wextra -c sub.c
sub.c: In function 'lookup':
sub.c:3:35: warning: array subscript has type 'char' [-Wchar-subscripts]
    3 | int lookup(char c) { return weight[c]; }
      |                                   ^
$ clang -std=c23 -Wall -Wextra -c sub.c
sub.c:3:35: warning: array subscript is of type 'char' [-Wchar-subscripts]
    3 | int lookup(char c) { return weight[c]; }
      |                                   ^~
1 warning generated.
```

A byte of `0xC3` is `-61` on x86 and `195` on Arm, so `weight[c]` indexes before the table
on one machine and inside it on the other. GCC and Clang name the same flag and word the
message a little differently.

## Compiler against compiler

Not every difference is documented. The standard says in 6.5.3.3p10 that the arguments of
a call can be evaluated in any order, which is *unspecified* behavior. Two compilers make
two choices:

```c
#include <stdio.h>

static int counter;
static int next(void) { return ++counter; }

int main(void) {
    printf("%d %d\n", next(), next());
    return 0;
}
```

```console
$ gcc -std=c23 ord.c -o ord && ./ord
2 1
$ clang -std=c23 ord.c -o ord && ./ord
1 2
```

Neither compiler is wrong, and neither is required to tell you which way it goes. Calls
with side effects in the arguments are the portability bug here, not the compiler.

## Library against library

The standard's library has the same freedom. `glibc` and `musl` are both conforming C
libraries, and this program asks them three things the standard leaves open:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    srand(1);
    int a = rand();
    int b = rand();
    printf("rand: %d %d\n", a, b);
    printf("null: %p\n", (void *)0);
    void *z = malloc(0);
    printf("malloc(0): %s\n", z ? "non-null" : "null");
    free(z);
    return 0;
}
```

```console
$ gcc -std=c23 lib.c -o lib && ./lib
rand: 1804289383 846930886
null: (nil)
malloc(0): non-null
$ musl-gcc -std=c23 -static lib.c -o lib-musl && ./lib-musl
rand: 0 740882966
null: 0
malloc(0): non-null
```

Same seed, same source, different numbers: 7.24.2.2 only promises that a given seed
repeats, not which numbers it produces. The `%p` line differs because 7.23.6.1 converts a
pointer "in an implementation-defined manner". And `malloc(0)` is implementation-defined
in 7.24.3p1, either a null pointer or a pointer you must not use: both libraries chose the
second, so here they agree, but code that tests the result of `malloc(0)` against null
is relying on a choice.

## Write code that does not depend on it

Six habits remove most of the dependency; the last one documents what you decided to
keep.

- Use `<stdint.h>` types when the width matters: `uint32_t`, `int64_t`, `uint8_t`.
  `int` and `long` are as wide as the target chose.
- Use `unsigned char` (or `uint8_t`) for bytes, and cast text to it before doing
  arithmetic. Reserve plain `char` for characters.
- Do not put two side effects in one call's arguments, and do not depend on printed
  forms such as `%p`. Print an address with a cast to `uintptr_t` if you need a number.
- Own the sequence if you need one: a small generator you wrote gives the same numbers
  everywhere, where `rand` does not.
- Use `memcpy` and shifts to read multi-byte values from a buffer, not a cast of a
  `char *` to an `int *`.
- Where you do assume something, say it with `static_assert`, so the build stops on a
  machine where the assumption fails instead of the program misbehaving.

```c
static_assert(sizeof(long) == 8, "this code assumes a 64-bit long");
static_assert((char)-1 < 0, "this code assumes a signed char");

int main(void) { return 0; }
```

```console
$ clang --target=i686-linux-gnu -std=c23 -fsyntax-only assume.c
assume.c:1:15: error: static assertion failed due to requirement 'sizeof(long) == 8': this code assumes a 64-bit long
1 error generated.
$ clang --target=aarch64-linux-gnu -std=c23 -fsyntax-only assume.c
assume.c:2:15: error: static assertion failed due to requirement '(char)-1 < 0': this code assumes a signed char
1 error generated.
$ gcc -m32 -std=c23 -fsyntax-only assume.c
assume.c:1:1: error: static assertion failed: "this code assumes a 64-bit long"
    1 | static_assert(sizeof(long) == 8, "this code assumes a 64-bit long");
      | ^~~~~~~~~~~~~
```

Each target trips a different assertion with a message that names the assumption. That is
better than a silent wrong answer, and it needs no run, only a compile for the target.

```quiz
id: impl-which-kind
question: "`printf(\"%d %d\\n\", next(), next())` prints `2 1` with GCC and `1 2` with Clang. What kind of behavior is the order of evaluation?"
options:
  - text: "Unspecified: several orders are allowed and the compiler need not document or keep one."
    correct: true
    why: "6.5.3.3p10 says the arguments can be evaluated in any order, which is the definition of unspecified."
  - text: "Implementation-defined: each compiler documents its choice."
    why: "Neither compiler documents the order, and nothing requires it to stay the same."
  - text: "Undefined: the program has no meaning."
    why: "Each order is allowed and the program is correct. Only the printed order varies."
  - text: "A bug in GCC or in Clang."
    why: "Both are conforming; the program is the one depending on a free choice."
explain: "The standard leaves the order of argument evaluation unspecified (6.5.3.3p10), so two conforming compilers may differ and neither is required to document it."
```

```quiz
id: impl-trace-char
question: "On x86-64 GCC, `char c = (char)200;` then `printf(\"%d\", c)` prints `-56`. What does the same code print on 64-bit Arm with GCC's default?"
options:
  - text: "`200`, because plain char is unsigned there."
    correct: true
    why: "The aarch64 target defines __CHAR_UNSIGNED__, so 200 fits and prints as 200."
  - text: "`-56`, because the standard fixes char as signed."
    why: "The standard leaves it implementation-defined (J.3.5 item 5)."
  - text: "`56`, because the sign bit is dropped."
    why: "An unsigned char keeps all eight bits, so the value is 200, not 56."
  - text: "Undefined behavior."
    why: "Converting 200 to char is implementation-defined, not undefined."
explain: "Plain char is unsigned on aarch64 and riscv64, so `(char)200` stays 200 there and is -56 on x86."
```

```quiz
id: impl-portable
question: "Which change makes a checksum loop give the same answer on x86 and on 64-bit Arm?"
options:
  - text: "Read the bytes as `unsigned char`."
    correct: true
    why: "An unsigned char has no sign to extend, so the value of each byte is the same everywhere."
  - text: "Compile with `-O2` on both machines."
    why: "Optimization does not decide char signedness."
  - text: "Compile with `-std=c23` on both machines."
    why: "The standard leaves the signedness of plain char open in every edition."
  - text: "Declare the sum as `long`."
    why: "A wider sum still adds the negative values on the signed-char machine."
explain: "Make the signedness explicit. `unsigned char` removes the choice, where flags and a wider sum do not."
```

## Make a checksum the same on both

The starter sums the bytes of a string that contains two high bytes. On this x86-64
sandbox it prints `150`; compiled with `-funsigned-char`, the machine's other choice, it
prints `662`. The correct byte sum is the second one. Fix it so both builds agree.

````task
id: char-portable
title: Make the checksum independent of char signedness
goal: |
  In `~/lab/standards-and-portability/char`, `main.c` sums the bytes of `"caf\xc3\xa9"`
  using plain `char`. Change it so the program prints `662` whether `char` is signed
  or unsigned, so that `gcc -fsigned-char` and `gcc -funsigned-char` agree.
hints:
  - "A high byte like `0xc3` is `-61` when `char` is signed and `195` when it is unsigned."
  - "Read each byte through an `unsigned char`: change the parameter, or cast `*s`."
  - "Compare both builds: `gcc -fsigned-char main.c -o s && gcc -funsigned-char main.c -o u && ./s && ./u`."
folder: /home/learner/lab/standards-and-portability/char
setup: |
  mkdir -p /home/learner/lab/standards-and-portability/char
  cd /home/learner/lab/standards-and-portability/char
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  static unsigned checksum(const char *s) {
      unsigned sum = 0;
      for (; *s; s++)
          sum += *s;
      return sum;
  }

  int main(void) {
      printf("%u\n", checksum("caf\xc3\xa9"));
      return 0;
  }
  C
checks:
  - name: the default build prints the unsigned byte sum
    run: cy-run /home/learner/lab/standards-and-portability/char
    expect: "662"
  - name: signed-char and unsigned-char builds agree
    run: |
      cd /home/learner/lab/standards-and-portability/char && t=$(mktemp -d) && gcc -std=c23 -fsigned-char main.c -o "$t/s" && gcc -std=c23 -funsigned-char main.c -o "$t/u" && a=$("$t/s") && b=$("$t/u") && [ "$a" = "$b" ] && echo "$a"
    expect: "662"
solution: |
  cd /home/learner/lab/standards-and-portability/char
  cat > main.c <<'C'
  #include <stdio.h>

  static unsigned checksum(const char *s) {
      unsigned sum = 0;
      for (; *s; s++)
          sum += (unsigned char)*s;
      return sum;
  }

  int main(void) {
      printf("%u\n", checksum("caf\xc3\xa9"));
      return 0;
  }
  C
  gcc -std=c23 -fsigned-char main.c -o s && ./s
  gcc -std=c23 -funsigned-char main.c -o u && ./u
````

````mistakes
Using plain `char` as a small integer. `-Wall` on GCC catches the index case:

```console
$ gcc -std=c23 -Wall -Wextra -c sub.c
sub.c: In function 'lookup':
sub.c:3:35: warning: array subscript has type 'char' [-Wchar-subscripts]
    3 | int lookup(char c) { return weight[c]; }
      |                                   ^
```

Fix it where the value is made, with `(unsigned char)c`, not by silencing the warning.

Testing your program on one machine and calling it portable. A program that prints the
same thing on x86 under glibc can still differ on Arm, on musl, or under the other
compiler. Build for the other targets (the next lesson shows how) and run the sizes and
the signedness through a `static_assert` so a wrong assumption stops the build.
````
