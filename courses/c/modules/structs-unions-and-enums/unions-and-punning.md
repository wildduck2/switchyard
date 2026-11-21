---
id: unions-and-punning
title: Unions and type punning
summary: Use a union to hold one of several values in the same storage, and to reinterpret an object's bytes, within the rules C allows.
minutes: 16
objectives:
  - Define a union and know its size is its largest member's
  - Read a value's bytes through a union member, the way C permits
  - Avoid the strict-aliasing trap of reinterpreting through a cast pointer
sources:
  - title: "cppreference: Union declaration"
    url: https://en.cppreference.com/w/c/language/union
  - title: "Modern C, 3rd edition: Unions and memory"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: Object representation and aliasing"
    url: https://en.cppreference.com/w/c/language/object
resources:
  - title: "GCC: Options controlling optimization (-fstrict-aliasing)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
    kind: docs
    note: What the compiler is allowed to assume about pointers of different types, and the flag that turns it off.
---

A *union* looks like a struct but works the opposite way. A struct holds all its
members at once, each at its own offset, while a union holds one of its members at a
time, all sharing the same storage from offset zero. Its size is its largest member's,
because that is the most it ever needs to hold. Unions do two jobs. They store a value
that is one of several alternatives, the basis of a tagged union two lessons on, and
they let you look at one object's bytes as if they were another type, which is called
type punning. This lesson covers the second job and the rule that keeps it legal.

## One storage, many views

Here is a union over the four bytes of a 32-bit value, viewed in three ways:

```c
#include <stdio.h>

union scalar {
    int    i;
    float  f;
    unsigned char bytes[4];
};

int main(void) {
    union scalar s;
    s.f = 1.0f;
    printf("sizeof(union scalar) = %zu\n", sizeof(union scalar));
    printf("1.0f as bytes: %02x %02x %02x %02x\n",
           s.bytes[0], s.bytes[1], s.bytes[2], s.bytes[3]);
    printf("same storage as int: 0x%08x\n", s.i);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra scalar.c -o scalar
$ ./scalar
sizeof(union scalar) = 4
1.0f as bytes: 00 00 80 3f
same storage as int: 0x3f800000
```

The union is 4 bytes, the size of its largest member, and all three members start at
offset 0. Writing `s.f = 1.0f` laid down the IEEE 754 bit pattern for 1.0. Reading
`s.bytes` then showed those four bytes, and reading `s.i` showed the same bits as an
integer, `0x3f800000`. The bytes print `00 00 80 3f`, low byte first, because x86-64
and Arm are both *little-endian*, storing the least significant byte at the lowest
address. This is type punning, looking at the stored object through a different member
from the one you wrote. In C, reading a union member other than the one last written is
allowed and reinterprets the bytes, so it is a supported way to inspect a
representation. That is a real difference from C++, where it is more restricted.

## The trap: punning through a cast pointer

The tempting shortcut is to skip the union and cast a pointer, by taking the address
of a `float`, calling it an `int *` and dereferencing it. That is *undefined behaviour*,
because of the *strict aliasing* rule. The compiler may assume that a `float` and an
`int` never name the same storage, and it optimizes on that assumption:

```c
#include <stdio.h>

int main(void) {
    float f = 1.0f;
    int *p = (int *)&f;      // reads a float's bytes as an int: breaks aliasing
    printf("0x%08x\n", *p);
    return 0;
}
```

GCC at `-O2` turns the assumption into a visible diagnostic. Having decided that `*p`,
an `int`, cannot alias `f`, a `float`, it concludes that `f`'s value never reaches the
read, and warns that `f` is used uninitialized:

```console
$ gcc -std=c23 -O2 -Wall -Wextra alias.c -o alias
alias.c: In function 'main':
alias.c:6:5: warning: 'f' is used uninitialized [-Wuninitialized]
    6 |     printf("0x%08x\n", *p);
      |     ^~~~~~~~~~~~~~~~~~~~~~
alias.c:4:11: note: 'f' declared here
    4 |     float f = 1.0f;
      |           ^
```

Clang at `-O2` gives no warning and, on this machine, happens to print the expected
bits:

```console
$ clang -std=c23 -O2 -Wall -Wextra alias.c -o alias
$ ./alias
0x3f800000
```

That Clang prints the expected value is the dangerous part. The code is still
undefined, and a different optimizer, target or surrounding code can make it compute
something else or drop the read entirely. Never trust a pun through a cast pointer
because it worked once. The two compilers disagree even on whether to warn, which is
the standard's freedom at work.

## The safe puns

Two forms are defined and portable. The union above is one, where you write one member
and read another. The other is `memcpy`, which copies bytes and makes no aliasing claim
at all:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    float f = 1.0f;
    unsigned int bits;
    memcpy(&bits, &f, sizeof bits);   // copy the bytes; no aliasing problem
    printf("0x%08x\n", bits);
    return 0;
}
```

```console
$ gcc -std=c23 -O2 -Wall -Wextra copy.c -o copy
$ ./copy
0x3f800000
```

`memcpy` reads `f` as raw bytes, as if through `unsigned char`, which may alias
anything, and writes them into `bits`, so there is no illegal reinterpretation for the
optimizer to exploit. The optimizer sees through a `memcpy` of a known size and emits
the same single move a cast would have, so this is as fast as the illegal version and
defined as well. When you must reinterpret bytes, use a union or `memcpy`, never a cast
pointer.

## Check yourself

```quiz
id: union-size
question: "`union u { char c; int i; double d; };` on 64-bit Linux. What is `sizeof(union u)`?"
options:
  - text: "8"
    correct: true
    why: "A union is as large as its largest member, and here `double` is 8 bytes."
  - text: "13"
    why: "A union does not sum its members, because they overlap in the same storage."
  - text: "4"
    why: "That is `int`'s size, but `double` is larger, so the union must fit the `double`."
  - text: "16"
    why: "The union is sized to its largest member, 8, not rounded to twice that."
explain: "All members of a union share one storage area starting at offset 0, so the union's size is the largest member's size."
```

```quiz
id: pun-pointer
question: "`float f = 2.0f; int x = *(int *)&f;` built with `-O2`. What is guaranteed about `x`?"
options:
  - text: "Nothing, because reading a `float` through an `int *` is undefined behaviour under strict aliasing."
    correct: true
    why: "The compiler may assume an `int` and a `float` never alias, so the read has no defined result."
  - text: "`x` holds the bit pattern of `2.0f`, 0x40000000."
    why: "It may come out that way, but the standard does not guarantee it, and relying on it means relying on undefined behaviour."
  - text: "`x` is 2, the value converted to an integer."
    why: "A pointer cast reinterprets bytes instead of converting the value, and in any case this read is undefined."
  - text: "The program always crashes."
    why: "Undefined behaviour need not crash, and here it often prints a plausible-looking wrong answer instead."
explain: "To reinterpret bytes legally, write and read a union member or use `memcpy`. A cast pointer between unrelated types breaks strict aliasing."
```

## Build it yourself

```task
id: split-a-float
title: Split a float into its bytes
goal: |
  In `~/lab/structs-unions-and-enums/bytes`, write `main.c` that uses a union to show
  the four bytes of the `float` value `-2.0f`, low byte first, and the same storage
  read as a 32-bit unsigned integer. It must print exactly:

  ```
  bytes: 00 00 00 c0
  as u32: 0xc0000000
  ```
hints:
  - "A `union { float f; unsigned char b[4]; unsigned u; }` views the same 4 bytes three ways."
  - "Write `.f = -2.0f`, then read `b[0]`..`b[3]` and `u`."
  - "`%02x` prints a byte as two hex digits, and `0x%08x` prints the 32-bit value."
folder: /home/learner/lab/structs-unions-and-enums/bytes
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/bytes
  [ -f /home/learner/lab/structs-unions-and-enums/bytes/main.c ] && exit 0
  cat > /home/learner/lab/structs-unions-and-enums/bytes/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("bytes: 00 00 00 00\n");
      printf("as u32: 0x00000000\n");
      return 0;
  }
  C
checks:
  - name: the float's bytes and integer view match
    run: cy-run /home/learner/lab/structs-unions-and-enums/bytes
    expect: |-
      bytes: 00 00 00 c0
      as u32: 0xc0000000
solution: |
  cd /home/learner/lab/structs-unions-and-enums/bytes
  cat > main.c <<'C'
  #include <stdio.h>

  union scalar {
      float f;
      unsigned char b[4];
      unsigned u;
  };

  int main(void) {
      union scalar s = { .f = -2.0f };
      printf("bytes: %02x %02x %02x %02x\n", s.b[0], s.b[1], s.b[2], s.b[3]);
      printf("as u32: 0x%08x\n", s.u);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The strict aliasing bug rarely shows up as a crash. It shows up as a value that is
right at `-O0` and wrong at `-O2`, because the compiler uses the aliasing assumption
only when it optimizes. The GCC warning from the lesson is the clue:

```console
$ gcc -std=c23 -O2 -Wall -Wextra alias.c -o alias
alias.c: In function 'main':
alias.c:6:5: warning: 'f' is used uninitialized [-Wuninitialized]
    6 |     printf("0x%08x\n", *p);
      |     ^~~~~~~~~~~~~~~~~~~~~~
alias.c:4:11: note: 'f' declared here
    4 |     float f = 1.0f;
      |           ^
```

Reading "'f' is used uninitialized" when you can see `f = 1.0f` just above looks
absurd, but it is the compiler telling you it has concluded that `*p` cannot be `f`, so
the assignment to `f` is dead. The fix is to stop punning through the cast, not to
silence the warning. Use the union or `memcpy`, and the value is both defined and the
same at every optimization level.
````
