---
id: layout-and-padding
title: Layout, padding and alignment
summary: Read a struct's real layout with offsetof, alignof and alignas, see why the compiler inserts padding, and reorder members to shrink the struct.
minutes: 18
objectives:
  - Explain why a struct is larger than the sum of its members and where the padding goes
  - Read a member's offset with offsetof and a type's requirement with alignof
  - Reorder members to remove padding, and force an alignment with alignas
sources:
  - title: "cppreference: offsetof"
    url: https://en.cppreference.com/w/c/types/offsetof
  - title: "cppreference: alignas and alignof"
    url: https://en.cppreference.com/w/c/language/_Alignas
  - title: "Modern C, 3rd edition: Memory and objects"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "N3220 (C23 working draft): 6.7.3.2 Structure and union specifiers"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
    kind: spec
    note: The paragraphs that permit padding between and after members, in the standard's own words.
  - title: "Wikipedia: Data structure alignment"
    url: https://en.wikipedia.org/wiki/Data_structure_alignment
    kind: article
    note: The padding and field-ordering rules this lesson applies, with more worked layouts.
---

In the last lesson `sizeof(struct packet)` came out as 16, the exact total of its
members, because each member already started on a suitable boundary. That does not
always happen. The compiler is free to leave gaps between members and after the last
one, and it does, because the processor loads an `int` fastest when the `int` sits at an
address that is a multiple of 4, and a `double` fastest at a multiple of 8. This
requirement is *alignment*. Every type has an address boundary its objects must start
on, and a struct has to place each member on that member's boundary, so it pads. This
lesson shows how to read the real layout and how to control it, which matters as soon
as a struct maps a file format, a wire protocol or a cache line.

## A struct that wastes half its space

Here is a record whose members are written in a careless order, a one-byte kind, a
four-byte id, a one-byte flag and an eight-byte value:

```c
#include <stdio.h>
#include <stddef.h>
#include <stdalign.h>

struct record {
    char   kind;     // 1 byte
    int    id;       // 4 bytes
    char   flag;     // 1 byte
    double value;    // 8 bytes
};

int main(void) {
    printf("sizeof(struct record)  = %zu\n", sizeof(struct record));
    printf("alignof(struct record) = %zu\n", alignof(struct record));
    printf("offset kind  = %zu\n", offsetof(struct record, kind));
    printf("offset id    = %zu\n", offsetof(struct record, id));
    printf("offset flag  = %zu\n", offsetof(struct record, flag));
    printf("offset value = %zu\n", offsetof(struct record, value));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra record.c -o record
$ ./record
sizeof(struct record)  = 24
alignof(struct record) = 8
offset kind  = 0
offset id    = 4
offset flag  = 8
offset value = 16
```

Three tools did the reading, and you already know `sizeof`. `offsetof(type, member)`,
from `<stddef.h>`, gives the byte offset of a member from the start of the struct.
`alignof(type)` gives a type's alignment, the boundary its objects must start on. In
C23 `alignof` is a keyword. Before C23 it came from `<stdalign.h>`, which the program
still includes and which no longer needs to be there. The struct is 24 bytes, not the
14 the members total, and the offsets say where the other 10 went.

## Reading the gaps

Line the offsets up against the bytes, and the padding is visible. `kind` is one byte
at offset 0, but `id` needs an address that is a multiple of 4, so three bytes are
wasted to push it to offset 4. `flag` is one byte at offset 8, but `value` needs a
multiple of 8, so seven bytes are wasted to push it to offset 16. The struct's own
alignment is 8, its largest member's, so its size is rounded up to a multiple of 8,
which 24 already is:

```text
byte:   0    1    2    3    4    5    6    7
      +----+----+----+----+----+----+----+----+
      |kind| pad  pad  pad |   id (4 bytes)    |
      +----+----+----+----+----+----+----+----+
byte:   8    9   10   11   12   13   14   15
      +----+----+----+----+----+----+----+----+
      |flag| pad  pad  pad  pad  pad  pad  pad |
      +----+----+----+----+----+----+----+----+
byte:  16   17   18   19   20   21   22   23
      +----+----+----+----+----+----+----+----+
      |            value (8 bytes)            |
      +----+----+----+----+----+----+----+----+
```

Ten of the twenty-four bytes are padding. The compiler followed a mechanical rule.
It walks the members in order, and before each one it skips forward to the next address
that satisfies that member's alignment. After the last member, it rounds the total up
to the struct's alignment. With that one rule you can predict any struct's size and
offsets by hand.

## Reorder, and the gaps close

All of that padding comes from the order of the members. Put the widest members first
and the small ones last, and most of the padding disappears:

```c
#include <stdio.h>
#include <stddef.h>

struct record {
    double value;    // 8 bytes, widest first
    int    id;       // 4 bytes
    char   kind;     // 1 byte
    char   flag;     // 1 byte
};

int main(void) {
    printf("sizeof(struct record) = %zu\n", sizeof(struct record));
    printf("offset value = %zu\n", offsetof(struct record, value));
    printf("offset id    = %zu\n", offsetof(struct record, id));
    printf("offset kind  = %zu\n", offsetof(struct record, kind));
    printf("offset flag  = %zu\n", offsetof(struct record, flag));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra packed.c -o packed
$ ./packed
sizeof(struct record) = 16
offset value = 0
offset id    = 8
offset kind  = 12
offset flag  = 13
```

The same four members now fit in 16 bytes instead of 24, a third smaller, with no
change to what the struct holds. `value` at offset 0 is aligned, `id` at 8 is a
multiple of 4, and `kind` and `flag` are single bytes that need no alignment, so they
sit at 12 and 13. Two tail bytes round the size up to a multiple of 8. Ordering members
from widest to narrowest is the habit that keeps a struct small, and it costs
nothing.

## Forcing an alignment with alignas

Sometimes you want more alignment than a type asks for. Two counters that different
threads update constantly should sit on separate cache lines, so that one thread's
writes do not slow the other's reads, a problem called false sharing. `alignas(N)`,
also a keyword in C23, sets a member's or a variable's alignment to `N` bytes:

```c
#include <stdio.h>
#include <stdalign.h>

struct counters {
    alignas(64) long hits;   // start this member on a 64-byte boundary
    long misses;
};

int main(void) {
    printf("sizeof(struct counters)  = %zu\n", sizeof(struct counters));
    printf("alignof(struct counters) = %zu\n", alignof(struct counters));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra counters.c -o counters
$ ./counters
sizeof(struct counters)  = 64
alignof(struct counters) = 64
```

Asking for `alignas(64)` on `hits` raised the whole struct's alignment to 64 and grew
its size to a full 64 bytes, the size of a cache line on most x86-64 processors.
Apple silicon uses 128-byte lines, so code tuned for false sharing often reads the line
size at run time instead of writing 64. `alignas` can only strengthen an alignment,
never weaken it below what the type needs, and asking for less is an error. Use it when
hardware or performance demands a boundary, not by default, since it trades space for
that guarantee.

## Check yourself

```quiz
id: predict-size
question: "On 64-bit Linux, `struct s { char a; long b; char c; };`. What is `sizeof(struct s)`, given `long` is 8 bytes and 8-aligned?"
options:
  - text: "24"
    correct: true
    why: "`a` at 0, 7 padding bytes, `b` at 8, `c` at 16, then 7 tail bytes to round 17 up to a multiple of 8."
  - text: "10"
    why: "That sums the members, 1 + 8 + 1, and ignores alignment, but `b` cannot sit at offset 1."
  - text: "16"
    why: "`c` sits at offset 16, so the struct must extend past 16 and round up to 24."
  - text: "17"
    why: "The size must be a multiple of the struct's alignment, 8, so 17 rounds up to 24."
explain: "`b` needs an 8-aligned offset, forcing padding after `a`, and the final size rounds up to the struct's 8-byte alignment."
```

```quiz
id: reorder-trace
question: "Reordered to `struct s { long b; char a; char c; };`. What is `sizeof` now?"
options:
  - text: "16"
    correct: true
    why: "`b` at 0, `a` at 8, `c` at 9, then 6 tail bytes round 10 up to a multiple of 8."
  - text: "24"
    why: "That was the badly ordered version, and putting the `long` first removes the gap before it."
  - text: "10"
    why: "The size still rounds up to the 8-byte alignment, so it cannot be 10."
  - text: "12"
    why: "The struct's alignment is 8, so its size is a multiple of 8, not 12."
explain: "With the widest member first, nothing needs padding before it. Only the tail padding to the 8-byte boundary remains, giving 16."
```

## Build it yourself

```task
id: shrink-the-struct
title: Shrink a packet descriptor
goal: |
  `~/lab/structs-unions-and-enums/layout/main.c` defines a `struct desc` whose members
  are ordered so that it wastes space, and prints its size as 24. Reorder the members
  so that the struct is as small as it can be, keeping all four, a `char version`, a
  `long offset`, a `char flags` and an `int length`, and print its real size. With a
  good order it prints exactly:

  ```
  sizeof(struct desc) = 16
  ```

  Do not change the member types or remove any member, only their order.
hints:
  - "Padding is inserted to align each member, so list the widest members first."
  - "`long`, 8 bytes, and `int`, 4 bytes, want aligned offsets, and two `char` members fit in any leftover bytes."
  - "`sizeof` reports the real size, so you do not type the number 16. You make the struct that size."
folder: /home/learner/lab/structs-unions-and-enums/layout
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/layout
  [ -f /home/learner/lab/structs-unions-and-enums/layout/main.c ] && exit 0
  cat > /home/learner/lab/structs-unions-and-enums/layout/main.c <<'C'
  #include <stdio.h>

  struct desc {
      char version;
      long offset;
      char flags;
      int  length;
  };

  int main(void) {
      printf("sizeof(struct desc) = %zu\n", sizeof(struct desc));
      return 0;
  }
  C
checks:
  - name: the reordered struct is 16 bytes
    run: cy-run /home/learner/lab/structs-unions-and-enums/layout
    expect: "sizeof(struct desc) = 16"
solution: |
  cd /home/learner/lab/structs-unions-and-enums/layout
  cat > main.c <<'C'
  #include <stdio.h>

  struct desc {
      long offset;
      int  length;
      char version;
      char flags;
  };

  int main(void) {
      printf("sizeof(struct desc) = %zu\n", sizeof(struct desc));
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
When you tune a layout, the compiler can point at every pad it inserts. `-Wpadded` is
off by default, because most structs are padded and you do not want the noise, but when
it is on it names each gap. Run on the `record.c` from the start of this lesson, GCC
reports each member it had to push forward:

```console
$ gcc -std=c23 -Wall -Wextra -Wpadded record.c -o record
record.c:7:12: warning: padding struct to align 'id' [-Wpadded]
    7 |     int    id;       // 4 bytes
      |            ^~
record.c:9:12: warning: padding struct to align 'value' [-Wpadded]
    9 |     double value;    // 8 bytes
      |            ^~~~~
```

Clang reports the same two pads and also counts the bytes:

```console
$ clang -std=c23 -Wall -Wextra -Wpadded record.c -o record
record.c:7:12: warning: padding struct 'struct record' with 3 bytes to align 'id' [-Wpadded]
    7 |     int    id;       // 4 bytes
      |            ^
record.c:9:12: warning: padding struct 'struct record' with 7 bytes to align 'value' [-Wpadded]
    9 |     double value;    // 8 bytes
      |            ^
2 warnings generated.
```

Do not leave `-Wpadded` on for a normal build. A padded struct is usually fine, and the
warning fires on almost all of them. Turn it on when a struct's size is part of a
contract, read the gaps it names, and reorder to close the ones that matter.
````
