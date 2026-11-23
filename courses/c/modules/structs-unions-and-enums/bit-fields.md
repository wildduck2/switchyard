---
id: bit-fields
title: Bit-fields
summary: Pack flags and small integers into named bit ranges inside a struct, and learn which parts of their behaviour the standard leaves to the compiler.
minutes: 15
objectives:
  - Declare a bit-field and pack several into one word
  - Read and write a bit-field like an ordinary member, and know it wraps silently
  - Name what the standard leaves implementation-defined about bit-fields
sources:
  - title: "cppreference: Bit-field"
    url: https://en.cppreference.com/w/c/language/bit_field
  - title: "Effective C, 2nd edition (Seacord)"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "Modern C, 3rd edition: Bit-level operations"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "N3220 (C23 working draft): 6.7.3.2 on bit-fields"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
    kind: spec
    note: The exact list of what a bit-field allows and what it leaves implementation-defined.
---

A protocol header often packs several small fields into one machine word, such as four
bits for a header length and one bit each for a handful of flags. You could do this
with shifts and masks by hand, and sometimes you should, but C offers a named
alternative. A *bit-field* is a struct member declared with a width in bits. The
compiler lays several of them inside one integer, and you read and write each one by
name. This lesson shows the convenience and then the sharp edges, because bit-fields
are the part of structs where the standard leaves the most to the compiler.

## Packing a header word

This is the word of a TCP segment that holds its flags and data offset, with each
field declared with a colon and a width in bits:

```c
#include <stdio.h>

struct tcp_bits {
    unsigned data_offset : 4;   // header length in 32-bit words, 0..15
    unsigned reserved    : 3;
    unsigned ns          : 1;
    unsigned cwr         : 1;
    unsigned ece         : 1;
    unsigned syn         : 1;
    unsigned ack         : 1;
};

int main(void) {
    struct tcp_bits b = { .data_offset = 5, .syn = 1, .ack = 1 };
    printf("sizeof(struct tcp_bits) = %zu\n", sizeof(struct tcp_bits));
    printf("data_offset=%u syn=%u ack=%u ns=%u\n",
           b.data_offset, b.syn, b.ack, b.ns);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra tcp.c -o tcp
$ ./tcp
sizeof(struct tcp_bits) = 4
data_offset=5 syn=1 ack=1 ns=0
```

The `: 4` after `data_offset` says that this member is four bits wide. Twelve bits of
fields are packed into one `unsigned`, and the whole struct is 4 bytes. You set and read
each field with the ordinary `.` operator, and a designated initializer names them like
any other member. A one-bit `unsigned` field holds 0 or 1, which is what you want for a
flag. This reads far better than `(word >> 28) & 0xF` scattered through the code.

The base type you declare the fields with, `unsigned` here, sets the storage unit the
compiler packs them into, so twelve bits declared over `unsigned` occupy a full 4-byte
`unsigned`. Declaring the same bits over `unsigned char` would pack them into bytes
instead, and the task below relies on that to fit a struct in a single byte. Standard C
only promises bit-fields of `bool`, `signed int`, `unsigned int` and, in C23,
`_BitInt`. Other types, such as `unsigned char`, are an extension that GCC and Clang
both accept.

## They wrap without warning

A bit-field holds only as many values as its width allows, so a 3-bit field holds 0
through 7. Store more, and the high bits are dropped, with no error at run time:

```c
#include <stdio.h>

struct s { unsigned n : 3; };   // holds 0..7

int main(void) {
    struct s x = { .n = 7 };
    x.n = x.n + 1;              // 8 does not fit in 3 bits
    printf("%u\n", x.n);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra wrap.c -o wrap
$ ./wrap
0
```

`7 + 1` is 8, which needs four bits. The field keeps the low three, which are all zero,
so it reads back as 0. The arithmetic itself happens in `int`, because the field is
promoted like every small integer, and only the store back into the narrow field
truncates. Treat a bit-field's width as a hard ceiling, as you would a `uint8_t`, and
check that a value fits before you assign it.

## What the standard does not pin down

Bit-fields buy convenience by giving up control. Several things about them are
*implementation-defined*, which means the compiler chooses and must document its
choice, so you cannot rely on them across compilers or platforms:

- The order in which fields are packed within their storage unit, low bits first or
  high bits first, is the compiler's choice. On 64-bit Linux, on x86-64 and Arm alike,
  `data_offset` lands in the low four bits, but a big-endian target may do the reverse.
  So a bit-field struct is not a portable way to overlay a wire format, and for that you
  use explicit shifts and masks.
- Whether a plain `int` bit-field is signed or unsigned is implementation-defined, so a
  one-bit `int field : 1` might hold 0 and -1 instead of 0 and 1. Always write
  `unsigned` or `signed` explicitly, never a bare `int`.
- Whether a field may straddle the boundary between two storage units, and how much
  the struct is aligned, is up to the compiler.

So use bit-fields for compact flags and small counters in memory that stay inside one
program, where the convenience is real and the layout matters to no one else. Use
hand-written shifts and masks as soon as the exact bit pattern has to match something
outside the program.

## Check yourself

```quiz
id: bitfield-wrap
question: "`struct s { unsigned n : 2; }; struct s x = { .n = 3 }; x.n = x.n + 2; printf(\"%u\\n\", x.n);`. What prints, or is it undefined?"
options:
  - text: "1"
    correct: true
    why: "A 2-bit field holds 0..3. `3 + 2` is 5, and the low two bits of 5, binary 101, are 01, which is 1."
  - text: "5"
    why: "5 does not fit in two bits, so the field keeps only the low two bits."
  - text: "3"
    why: "The field does not stop at its maximum. It truncates to the low bits."
  - text: "It is undefined behaviour."
    why: "Storing an out-of-range value into an unsigned bit-field truncates it, which is defined behaviour."
explain: "An unsigned bit-field keeps the low `width` bits of what you store. 5 is `101`, so a 2-bit field reads back as `01`, which is 1."
```

```quiz
id: bitfield-portable
question: "Why is a bit-field struct a poor way to decode a network packet's header word?"
options:
  - text: "The order fields pack within a word is implementation-defined, so the bit positions are not guaranteed to match the wire format."
    correct: true
    why: "Packing order and straddling are the compiler's choice, so two compilers may place the same field in different bits."
  - text: "Bit-fields cannot be read, only written."
    why: "A bit-field reads and writes like any member, so readability is not the problem."
  - text: "A struct with bit-fields cannot be placed in an array."
    why: "It can. The issue is the bit layout, not aggregation."
  - text: "Bit-fields are slower than the equivalent masks."
    why: "The compiler emits the same shifts and masks, so speed is not the portability problem here."
explain: "Field packing order and alignment are implementation-defined. For an external format, use explicit shifts and masks on a fixed-width integer."
```

## Build it yourself

```task
id: pack-flags
title: Pack permission bits
goal: |
  In `~/lab/structs-unions-and-enums/perms`, write `main.c` that defines a
  `struct perms` with three one-bit `unsigned char` fields `read`, `write` and
  `execute`, in that order, plus a 5-bit `unsigned char` field `owner_id`. Build one
  with read and execute set, write not set, and `owner_id` 20, and print exactly:

  ```
  sizeof(struct perms) = 1
  r=1 w=0 x=1 owner=20
  ```

  The whole struct must fit in a single byte, which is why the fields use an
  `unsigned char` base type rather than `unsigned`.
hints:
  - "A one-bit field is `unsigned char read : 1;`, a five-bit field `unsigned char owner_id : 5;`."
  - "3 one-bit fields plus a 5-bit field make 8 bits, and declaring them over `unsigned char` keeps the storage unit one byte."
  - "Set them with a designated initializer, as in `{ .read = 1, .execute = 1, .owner_id = 20 }`."
folder: /home/learner/lab/structs-unions-and-enums/perms
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/perms
  [ -f /home/learner/lab/structs-unions-and-enums/perms/main.c ] && exit 0
  cat > /home/learner/lab/structs-unions-and-enums/perms/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("sizeof(struct perms) = 0\n");
      printf("r=0 w=0 x=0 owner=0\n");
      return 0;
  }
  C
checks:
  - name: the flags pack into one byte
    run: cy-run /home/learner/lab/structs-unions-and-enums/perms
    expect: |-
      sizeof(struct perms) = 1
      r=1 w=0 x=1 owner=20
solution: |
  cd /home/learner/lab/structs-unions-and-enums/perms
  cat > main.c <<'C'
  #include <stdio.h>

  struct perms {
      unsigned char read     : 1;
      unsigned char write    : 1;
      unsigned char execute  : 1;
      unsigned char owner_id : 5;
  };

  int main(void) {
      struct perms p = { .read = 1, .execute = 1, .owner_id = 20 };
      printf("sizeof(struct perms) = %zu\n", sizeof(struct perms));
      printf("r=%u w=%u x=%u owner=%u\n", p.read, p.write, p.execute, p.owner_id);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Assigning a constant that does not fit a bit-field is one of the few bit-field
mistakes the compiler can catch at compile time, because it knows both the width and
the value. Here a 3-bit field is given 9:

```console
$ gcc -std=c23 -Wall -Wextra over.c -o over
over.c: In function 'main':
over.c:4:25: warning: unsigned conversion from 'int' to 'unsigned char:3' changes value from '9' to '1' [-Woverflow]
    4 |     struct s x = { .n = 9 };    // 9 cannot be represented in 3 bits
      |                         ^
```

Clang words it as a truncation and gives the feature its own warning name,
`-Wbitfield-constant-conversion`:

```console
$ clang -std=c23 -Wall -Wextra over.c -o over
over.c:4:25: warning: implicit truncation from 'int' to bit-field changes value from 9 to 1 [-Wbitfield-constant-conversion]
    4 |     struct s x = { .n = 9 };    // 9 cannot be represented in 3 bits
      |                         ^
1 warning generated.
```

Both tell you the value that will be stored, `1`, so the warning is worth reading
instead of silencing. It has a limit, though. It fires only for a constant the compiler
can see. The run-time wrap from the earlier example, `x.n = x.n + 1`, gets no warning at
all, because the compiler cannot know the value in advance.
````
