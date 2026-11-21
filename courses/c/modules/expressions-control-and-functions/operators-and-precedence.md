---
id: operators-and-precedence
title: Operators and precedence
summary: Read any C expression the way the compiler groups it, by precedence and associativity, and use the bitwise and shift operators to pack and test the bits of a flags byte.
minutes: 16
objectives:
  - Group an expression by operator precedence and associativity before reading its value
  - Set, clear, test and toggle bits with the bitwise and shift operators
  - Recognize the precedence traps the compilers warn about and parenthesize them
sources:
  - title: "Modern C, 3rd edition: Operators and expressions"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "C operator precedence"
    url: https://en.cppreference.com/w/c/language/operator_precedence
  - title: "GCC warning options: -Wparentheses"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "Bitwise and shift operators"
    url: https://en.cppreference.com/w/c/language/operator_arithmetic
    kind: reference
    note: The bitwise and shift operators in full, with their result types and the promotion rules.
---

A line like `flags & 1 == 0` is not ambiguous to the compiler. C has a fixed table of
about fifteen *precedence* levels, which say which operator binds tighter, and within
a level an *associativity*, which says which way equal operators group. The compiler
applies that table without comment, and if your picture of it is wrong, your code does
something other than what you read. This lesson is about reading an expression the way
the compiler groups it, and about the bitwise operators, where the grouping is easiest
to get wrong.

## Precedence groups an expression into a tree

Every expression is a tree. `2 + 3 * 4` is `2 + (3 * 4)` because `*` has higher
precedence than `+`, so the multiplication forms a subtree under the addition. You
read this one without thinking, because it matches arithmetic. The trouble comes from
the operators whose precedence does not match your intuition.

```text
flags & 1 == 0        is grouped as        flags & (1 == 0)

        &                                        &
       / \                                      / \
   flags  == 0         NOT THIS:          flags   ==
         (what you                               /  \
          wanted)                               1    0
```

The comparison operators (`==`, `!=`, `<`, `>`) bind tighter than the bitwise
operators (`&`, `^`, `|`). So `flags & 1 == 0` means `flags & (1 == 0)`, which is
`flags & 0`, which is `0` every time, whatever `flags` holds. Here is that bug in a
program that checks one bit of a packet's flags byte:

```c
#include <stdio.h>

int main(void) {
    unsigned flags = 0x10u;        // the FIN bit (bit 0) is NOT set here
    if (flags & 1u == 0)           // meant: is the FIN bit clear?
        printf("FIN clear\n");
    else
        printf("FIN set\n");
    return 0;
}
```

The FIN bit is clear, so this should print `FIN clear`. It does not:

```console
$ gcc -std=c23 -Wall -Wextra prec.c -o prec
prec.c: In function 'main':
prec.c:5:15: warning: suggest parentheses around comparison in operand of '&' [-Wparentheses]
    5 |     if (flags & 1u == 0)           // meant: is the FIN bit clear?
      |               ^
$ ./prec
FIN set
```

The condition became `flags & (1u == 0)`, which is `flags & 0u`, which is `0`. That is
false, so the `else` ran. The fix is a pair of parentheses that make the grouping say
what you mean: `(flags & 1u) == 0`.

Clang warns about the same line, and its two notes spell out both ways to fix it:

```console
$ clang -std=c23 -Wall -Wextra prec.c -o prec
prec.c:5:15: warning: & has lower precedence than ==; == will be evaluated first [-Wparentheses]
    5 |     if (flags & 1u == 0)           // meant: is the FIN bit clear?
      |               ^~~~~~~~~
prec.c:5:15: note: place parentheses around the '==' expression to silence this warning
    5 |     if (flags & 1u == 0)           // meant: is the FIN bit clear?
      |               ^
      |                 (      )
prec.c:5:15: note: place parentheses around the & expression to evaluate it first
    5 |     if (flags & 1u == 0)           // meant: is the FIN bit clear?
      |               ^
      |         (         )
1 warning generated.
```

GCC names the warning, `-Wparentheses`, in one line. Clang's two notes draw the two
places a pair of parentheses could go, one around the `==` comparison and one around
the `&`. Both compilers warn here because the mistake is
so common. The rule to remember is to parenthesize whenever you mix bitwise operators
with comparisons or arithmetic, instead of trying to remember whether `&` or `==` wins.

## The bitwise operators work on the bits

A value's bits are a row of flags you can address one at a time. Four operators and
two shifts are all you need:

- `&` (AND) is 1 only where both operands are 1. `x & mask` keeps the bits `mask`
  selects and zeroes the rest, which is called masking.
- `|` (OR) is 1 where either is 1. `x | mask` turns the `mask` bits on.
- `^` (XOR) is 1 where the operands differ. `x ^ mask` flips the `mask` bits.
- `~` (NOT) flips every bit of its one operand.
- `x << n` shifts the bits left by `n` places, filling with zeros, and `x >> n` shifts
  right. On unsigned values a left shift by `n` multiplies by 2 to the `n`.

`1u << n` is the single-bit mask for bit `n`, counting from 0 at the low end, and the
other idioms are built from it. Here is a permission byte, like a file's `rwx` bits,
built and queried with these operators:

```c
#include <stdio.h>

int main(void) {
    unsigned char perm = 0;          // read=bit 2, write=bit 1, exec=bit 0
    perm = perm | (1u << 2);         // set read
    perm = perm | (1u << 1);         // set write
    printf("perm   = %u (0b%c%c%c)\n", perm,
        (perm >> 2) & 1 ? '1' : '0',
        (perm >> 1) & 1 ? '1' : '0',
        (perm >> 0) & 1 ? '1' : '0');
    printf("read?  %d\n", (perm & (1u << 2)) != 0);
    printf("exec?  %d\n", (perm & (1u << 0)) != 0);
    perm = perm & ~(1u << 1);        // clear write
    printf("after clear write = %u\n", perm);
    printf("toggle read: %u\n", perm ^ (1u << 2));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bits.c -o bits
$ ./bits
perm   = 6 (0b110)
read?  1
exec?  0
after clear write = 4
toggle read: 0
```

Read it line by line. Setting read and write gives `0b110`, which is 6. Reading bit 2
with the mask `(1u << 2)` gives a nonzero value, so `read?` is 1, and bit 0 was never
set, so `exec?` is 0. Clearing write ANDs with `~(1u << 1)`, the mask with every bit set
except bit 1, which leaves `0b100`, or 4. XOR with the read mask toggles bit 2 off,
leaving 0. Look also at `(perm >> 2) & 1`, which shifts the bit you want down to
position 0 and then masks it with 1.

```warning Shift only by less than the width, and prefer unsigned
Shifting by a count at or above the type's width, such as `1u << 32` for a 32-bit
`unsigned`, is undefined behavior, not zero. Shifting a signed value left into or past
the sign bit is undefined too. Do bit work on `unsigned` types, where the bits mean
exactly what they look like.
```

## Associativity settles the ties

When two operators are on the same precedence level, associativity decides the
grouping. Most binary operators are left-associative, so `100 - 30 - 20` is
`(100 - 30) - 20`, which is 50, not `100 - (30 - 20)`, which is 90. Assignment is the
exception and groups to the right. `a = b = 0` is `a = (b = 0)`, so both end up 0. The
reference table lists the associativity of every row, and when an expression surprises
you, that column is usually the reason.

```quiz
id: and-eq-grouping
question: "`unsigned v = 6;` What does `v & 2 == 2` evaluate to?"
options:
  - text: "0"
    correct: true
    why: "`==` binds tighter, so this is `v & (2 == 2)` = `v & 1` = `6 & 1` = 0."
  - text: "2"
    why: That is the value of `v & 2` on its own. Here `==` groups first, so the expression is `v & (2 == 2)`.
  - text: "1"
    why: "`2 == 2` is 1, but then `6 & 1` is 0, not 1."
  - text: "6"
    why: "`&` does not bind tighter than `==`, so the comparison groups first."
explain: "`==` has higher precedence than `&`, so `v & 2 == 2` is `v & (2 == 2)` = `v & 1` = 0. To test the bit, write `(v & 2) == 2`."
```

```quiz
id: mask-trace
question: "What does this print? `unsigned x = 0b1011u; printf(\"%u\\n\", x & ~(1u << 0));`"
options:
  - text: "10"
    correct: true
    why: "`~(1u << 0)` clears bit 0, and `0b1011 & 0b…1110` is `0b1010`, which is 10."
  - text: "11"
    why: That is `x` unchanged. The AND with the inverted mask clears the low bit.
  - text: "1"
    why: "`1u << 0` is 1, but the `~` inverts it to a mask that clears bit 0, and the result is the whole value minus that bit."
  - text: "8"
    why: Only bit 0 is cleared, not bits 0 and 1, so bits 1 and 3 stay set.
explain: "`1u << 0` is `0b0001`, and `~` makes it `…11111110`. ANDing clears bit 0 of `0b1011`, giving `0b1010`, which is 10."
```

## Pack three bytes into a color

A 24-bit color is three 8-bit channels packed into one integer, with red in bits 16 to
23, green in bits 8 to 15 and blue in bits 0 to 7. Building that value takes only
shifts and ORs.

```task
id: pack-rgb
title: Pack a color from its channels
goal: |
  In `~/lab/expressions-control-and-functions/color`, finish `pack_rgb` in `color.c`
  so it packs three channel bytes into one `0xRRGGBB` value. For example
  `pack_rgb(0x12, 0x34, 0x56)` must return `0x123456`. Use the shift and OR
  operators, and assume each argument already fits in a byte.
hints:
  - "Red belongs in bits 16 to 23, so shift it left by 16. Shift green by 8, and leave blue where it is."
  - "Combine the three shifted channels with `|`."
folder: /home/learner/lab/expressions-control-and-functions/color
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/color
  cd /home/learner/lab/expressions-control-and-functions/color
  [ -f color.h ] || cat > color.h <<'H'
  unsigned pack_rgb(unsigned r, unsigned g, unsigned b);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "color.h"
  int main(void) { printf("%06x\n", pack_rgb(0x12, 0x34, 0x56)); return 0; }
  M
  [ -f color.c ] || cat > color.c <<'C'
  #include "color.h"
  unsigned pack_rgb(unsigned r, unsigned g, unsigned b) {
      return 0;   /* TODO: pack the channels */
  }
  C
checks:
  - name: pack_rgb packs the channels
    run: |
      cy-test /home/learner/lab/expressions-control-and-functions/color <<'T'
      #include <cy/assert.h>
      #include "color.h"
      CY_TEST(packs) {
          CY_ASSERT_EQ(pack_rgb(0x12, 0x34, 0x56), 0x123456u);
          CY_ASSERT_EQ(pack_rgb(0x00, 0x00, 0xFF), 0x0000FFu);
          CY_ASSERT_EQ(pack_rgb(0xFF, 0x00, 0x00), 0xFF0000u);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/color
  cat > color.c <<'C'
  #include "color.h"
  unsigned pack_rgb(unsigned r, unsigned g, unsigned b) {
      return (r << 16) | (g << 8) | b;
  }
  C
  cy-build .
```

````mistakes
A classic precedence bug is a shift written without parentheses next to arithmetic.
Shift binds less tightly than `+` and `-`, so a byte offset computed inline goes wrong:

```console
$ gcc -std=c23 -Wall -Wextra off.c -o off
off.c: In function 'main':
off.c:4:25: warning: suggest parentheses around '+' inside '<<' [-Wparentheses]
    4 |     printf("%u\n", base << 4 + 1);   // meant (base << 4) + 1
      |                         ^~
$ ./off
32
```

`base << 4 + 1` is `base << (4 + 1)`, which is `1 << 5`, or 32, not `(1 << 4) + 1`,
which is 17. GCC catches this one with `-Wparentheses` too, but there are many
precedence mix-ups it cannot guess at. When a shift sits next to `+` or `-`,
parenthesize the shift instead of waiting for a warning.
````
