---
id: integer-types
title: The integer types
summary: Use C's built-in integer types and the exact-width types from <stdint.h>, and read any type's range from <limits.h> instead of guessing it.
minutes: 16
objectives:
  - Name the standard integer types and their signed and unsigned forms
  - Pick an exact-width type from <stdint.h> when a size must be fixed
  - Read a type's minimum and maximum from <limits.h> rather than hard-coding them
sources:
  - title: "cppreference: Arithmetic types"
    url: https://en.cppreference.com/w/c/language/arithmetic_types
  - title: "cppreference: Fixed width integer types"
    url: https://en.cppreference.com/w/c/types/integer
  - title: "Modern C, 3rd edition: Basic values and data"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "limits.h(0p) in POSIX"
    url: https://man7.org/linux/man-pages/man0/limits.h.0p.html
    kind: reference
    note: The full list of range macros, one per type.
  - title: "Beej's Guide to C: Types"
    url: https://beej.us/guide/bgc/html/split/types.html
    kind: guide
    note: A relaxed tour of the same types with more examples.
---

In most languages an integer is just `int`, and its size is the runtime's business.
C hands that choice to you, because the number you pick becomes real bytes in a
packet, a file header or a register. Store a frame length in a type that is one byte
too small and the value silently loses its top half. This lesson is about naming the
right integer type and knowing, exactly, what it can hold.

## The built-in types

C has a short list of signed integer types, each with an unsigned twin. In order of
their guaranteed minimum size: **`char`** (one byte), **`short`**, **`int`**,
**`long`** and **`long long`**. "Guaranteed minimum" is the catch: the standard fixes
only lower bounds (an `int` is at least 16 bits, a `long` at least 32), so the real
width depends on the platform. On the Linux x86-64 machine this course runs on, the
widths are fixed and worth memorizing:

```c
#include <stdio.h>
#include <limits.h>

int main(void) {
    printf("char is %d bytes\n", (int)sizeof(char));
    printf("int  is %d bytes\n", (int)sizeof(int));
    printf("long is %d bytes\n", (int)sizeof(long));
    printf("long long is %d bytes\n", (int)sizeof(long long));
    printf("\n");
    printf("SCHAR_MIN %d  SCHAR_MAX %d  UCHAR_MAX %d\n", SCHAR_MIN, SCHAR_MAX, UCHAR_MAX);
    printf("SHRT_MIN %d  SHRT_MAX %d\n", SHRT_MIN, SHRT_MAX);
    printf("INT_MIN %d  INT_MAX %d\n", INT_MIN, INT_MAX);
    printf("UINT_MAX %u\n", UINT_MAX);
    printf("LONG_MAX %ld\n", LONG_MAX);
    printf("LLONG_MAX %lld\n", LLONG_MAX);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra limits.c -o limits
$ ./limits
char is 1 bytes
int  is 4 bytes
long is 8 bytes
long long is 8 bytes

SCHAR_MIN -128  SCHAR_MAX 127  UCHAR_MAX 255
SHRT_MIN -32768  SHRT_MAX 32767
INT_MIN -2147483648  INT_MAX 2147483647
UINT_MAX 4294967295
LONG_MAX 9223372036854775807
LLONG_MAX 9223372036854775807
```

`sizeof` gives a type's size in bytes, and the course prints it cast to `int` so the
`%d` matches. The macros come from **`<limits.h>`**, the header that names every
integer type's range. `SCHAR_MIN` is the smallest `signed char`, `UINT_MAX` the
largest `unsigned int`, and so on. Reading a bound from this header instead of
writing `2147483647` by hand means your code stays correct if it is ever built where
an `int` is wider or narrower.

Notice the ranges. An 8-bit signed type runs -128 to 127; its unsigned form runs 0 to
255. That asymmetry (one extra negative value) is the two's-complement representation,
which C23 now requires for every signed type. The next lessons lean on it.

## When the size must be exact

A packet header says "this field is a 32-bit unsigned offset". You cannot write that
with `int`, whose width is only a minimum. C solves this in **`<stdint.h>`**, which
gives each common width a name: `int8_t`, `uint8_t`, `int16_t`, `int32_t`,
`uint32_t`, `int64_t`, `uint64_t`. Each is exactly that many bits, with no padding,
on any platform that can offer it. A companion header, `<inttypes.h>`, provides the
right `printf` format for each, so you never have to guess whether `int32_t` wants
`%d` or `%ld`.

```c
#include <stdio.h>
#include <stdint.h>
#include <inttypes.h>

int main(void) {
    uint8_t  seq   = 250;
    int32_t  delta = -1000;
    uint64_t total = 5000000000;

    printf("seq=%" PRIu8 " delta=%" PRId32 " total=%" PRIu64 "\n", seq, delta, total);
    printf("widths: %d %d %d bytes\n",
           (int)sizeof(seq), (int)sizeof(delta), (int)sizeof(total));
    printf("INT32_MAX=%" PRId32 "  UINT8_MAX=%" PRIu8 "\n", INT32_MAX, (uint8_t)UINT8_MAX);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra fixed.c -o fixed
$ ./fixed
seq=250 delta=-1000 total=5000000000
widths: 1 4 8 bytes
INT32_MAX=2147483647  UINT8_MAX=255
```

`PRIu8` expands to the format string piece for a `uint8_t`, and the `"..." PRIu8
"..."` is ordinary string-literal concatenation. `<stdint.h>` also carries the range
macros for these types, `INT32_MAX` and `UINT8_MAX`, the fixed-width cousins of the
`<limits.h>` ones.

Reach for an exact-width type when the width is part of the contract: a wire format,
a file layout, a hardware register. For an ordinary loop counter or a size, plain
`int` or the unsigned `size_t` is friendlier, because the compiler picks the width
the machine handles fastest. `<stdint.h>` offers `int_least32_t` (at least 32 bits,
smallest such) and `int_fast32_t` (at least 32 bits, fastest) for when you want a
floor but not an exact size.

## A fixed width is a fixed ceiling

An exact-width type is exact in both directions: it cannot grow. A `uint8_t` holds 0
to 255, and 255 plus one does not become 256.

```c
#include <stdio.h>
#include <stdint.h>

int main(void) {
    uint8_t seq = 255;
    seq = seq + 1;
    printf("after 255+1 in a uint8_t: %d\n", (int)seq);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra width.c -o width
$ ./width
after 255+1 in a uint8_t: 0
```

The counter wrapped around to 0. That is the defined behaviour of an unsigned type,
and a later lesson is entirely about why it wraps cleanly while the signed version
is a trap. For now the lesson is narrower: a type's width is a
hard ceiling, so the first question about any integer is "how big can this value
get?", and the second is "which type's range covers it?".

## Check yourself

```quiz
id: minimum-sizes
question: What does the C standard guarantee about the size of an `int`?
options:
  - text: It is at least 16 bits; the exact width is up to the platform.
    correct: true
    why: The standard fixes a minimum range, and `int` must hold at least -32767 to 32767.
  - text: It is exactly 32 bits on every platform.
    why: That is common, but it is the platform's choice, not the standard's. Use `int32_t` when you need exactly 32 bits.
  - text: It is the same size as a pointer.
    why: No such rule exists; on x86-64 an `int` is 4 bytes and a pointer is 8.
  - text: It is whatever `long` is.
    why: "`long` has its own, larger minimum; here `int` is 4 bytes and `long` is 8."
explain: Only minimum ranges are fixed. When an exact width matters, name it with a `<stdint.h>` type.
```

```quiz
id: trace-uint8-wrap
question: "`uint8_t x = 250; x = x + 10;` then `printf(\"%d\\n\", (int)x);`. What prints, or is it undefined?"
options:
  - text: "4"
    correct: true
    why: 260 does not fit in 0..255, so an unsigned type wraps 260 to 260 - 256 = 4.
  - text: "260"
    why: A `uint8_t` tops out at 255; it cannot hold 260.
  - text: "It is undefined behaviour."
    why: "Unsigned overflow is defined: it wraps modulo 256. Signed overflow would be undefined."
  - text: "255"
    why: The type does not saturate at its maximum; it wraps around.
explain: "An unsigned type of N bits computes modulo 2^N. 260 mod 256 is 4, a defined result."
```

```quiz
id: which-header
question: Which header gives you `INT_MAX` and `UINT_MAX`?
options:
  - text: "`<limits.h>`"
    correct: true
    why: It names the range of every standard integer type.
  - text: "`<stdint.h>`"
    why: That one holds the fixed-width types and their macros like `INT32_MAX`, not `INT_MAX`.
  - text: "`<stdio.h>`"
    why: That is input and output, where `printf` lives.
  - text: "`<float.h>`"
    why: That describes the floating types, covered in a later lesson.
explain: "`<limits.h>` for the built-in integer types; `<stdint.h>` for the fixed-width ones."
```

## Build it yourself

```task
id: header-sizes
title: Size a file header
goal: |
  A file header has three fields: a 1-byte `version`, a 4-byte `length`, and an
  8-byte `offset`. In `~/lab/types-and-arithmetic/header`, write `main.c` with
  `version` as a `uint8_t`, `length` as a `uint32_t`, and `offset` as a `uint64_t`,
  and print exactly:

  ```
  header is 13 bytes
  version holds up to 255
  length holds up to 4294967295
  offset holds up to 18446744073709551615
  ```

  Use `sizeof` for the total and the `UINT*_MAX` macros from `<stdint.h>` for the
  ceilings, not typed-out numbers.
hints:
  - "`<stdint.h>` has `uint8_t`, `uint32_t` and `uint64_t`, plus `UINT8_MAX`, `UINT32_MAX` and `UINT64_MAX`."
  - "`<inttypes.h>` gives `PRIu8`, `PRIu32` and `PRIu64` so each value prints with the right format."
folder: /home/learner/lab/types-and-arithmetic/header
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/header
  [ -f /home/learner/lab/types-and-arithmetic/header/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/header/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("header is 0 bytes\n");
      return 0;
  }
  C
checks:
  - name: the program reports the sizes and ceilings
    run: cy-run /home/learner/lab/types-and-arithmetic/header
    expect: |-
      header is 13 bytes
      version holds up to 255
      length holds up to 4294967295
      offset holds up to 18446744073709551615
solution: |
  cd /home/learner/lab/types-and-arithmetic/header
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdint.h>
  #include <inttypes.h>

  int main(void) {
      uint8_t  version = 0;
      uint32_t length  = 0;
      uint64_t offset  = 0;
      int total = (int)sizeof(version) + (int)sizeof(length) + (int)sizeof(offset);

      printf("header is %d bytes\n", total);
      printf("version holds up to %" PRIu8 "\n", (uint8_t)UINT8_MAX);
      printf("length holds up to %" PRIu32 "\n", (uint32_t)UINT32_MAX);
      printf("offset holds up to %" PRIu64 "\n", (uint64_t)UINT64_MAX);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The commonest range mistake is a `printf` format that does not match its argument.
Here a `long` value is printed with `%d`, which expects an `int`:

```console
$ gcc -std=c23 -Wall -Wextra badfmt.c -o badfmt
badfmt.c: In function 'main':
badfmt.c:4:34: warning: format '%d' expects argument of type 'int', but argument 2 has type 'long int' [-Wformat=]
    4 |     printf("the largest long is %d\n", LONG_MAX);
      |                                 ~^
      |                                  |
      |                                  int
      |                                 %ld
```

`-Wformat`, part of `-Wall`, caught it and even suggested `%ld`. The program still
compiles, but the output is garbage (`-1` here), because `printf` reads the wrong
number of bytes off the stack. Clang words the same warning differently and points
at the macro the value came from:

```console
$ clang -std=c23 -Wall -Wextra badfmt.c -o badfmt
badfmt.c:4:40: warning: format specifies type 'int' but the argument has type 'long' [-Wformat]
    4 |     printf("the largest long is %d\n", LONG_MAX);
      |                                 ~~     ^~~~~~~~
      |                                 %ld
```

The fix is either the right format (`%ld`) or, for a fixed-width type, the matching
`PRId*` macro from `<inttypes.h>`.
````
