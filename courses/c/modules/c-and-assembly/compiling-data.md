---
id: compiling-data
title: How data compiles
summary: "See struct field access become a fixed byte offset from a base pointer, and array indexing become base-plus-index-times-scale, the addressing mode x86 has in hardware."
minutes: 16
objectives:
  - Read a struct field access as a constant offset from the base register
  - Read an array index as a base + index*scale addressing mode
  - Relate a field's offset in the assembly to the struct's layout and padding
sources:
  - title: "System V x86-64 psABI: aggregates and layout"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "cppreference: struct and member access"
    url: https://en.cppreference.com/w/c/language/struct
  - title: "Modern C, 3rd edition: pointers and aggregates"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "offsetof"
    url: https://en.cppreference.com/w/c/types/offsetof
    kind: reference
    note: The macro that reports a field's byte offset, which the assembly then confirms.
---

A struct in C is not a dictionary looked up by name at run time. Its field names exist
only at compile time; by the time the program runs, a field is a fixed number of bytes
from the start of the struct, and reading `p->dst` is reading a known offset from the
address in a register. Arrays are the same idea with the offset computed from an index.
This lesson shows both, because once you see that field access and indexing are just
address arithmetic, the memory layout of your data becomes visible in the assembly.

## A struct is a base and offsets

Take a packet header, four fields of different widths:

```c
struct packet {
    unsigned int   src;   // 4 bytes
    unsigned int   dst;   // 4 bytes
    unsigned short len;   // 2 bytes
    unsigned char  ttl;   // 1 byte
};

unsigned int  dst_of(struct packet *p) { return p->dst; }
unsigned char ttl_of(struct packet *p) { return p->ttl; }
```

```console
$ cy-asm packet.c
dst_of:                                 # @dst_of
	mov	eax, dword ptr [rdi + 4]
	ret
ttl_of:                                 # @ttl_of
	movzx	eax, byte ptr [rdi + 10]
	ret
```

The pointer `p` is the first argument, so it is in `rdi`. Reading `p->dst` is
`mov eax, dword ptr [rdi + 4]`: go 4 bytes past the base and read a `dword` (32 bits).
The field name `dst` has become the constant `4`, because `src` occupies bytes 0 to 3
and `dst` begins at byte 4. Reading `p->ttl` is `movzx eax, byte ptr [rdi + 10]`:
**movzx** ("move with zero-extend") loads one byte and clears the upper bits of `eax`,
and the offset is `10`, not `9`.

Why 10? The layout has a gap:

```text
offset:  0    1    2    3    4    5    6    7    8    9    10   11
field:  [------ src ------] [------ dst ------] [-- len --][ttl][pad]
```

`len` is a 2-byte `short`, so it wants a 2-byte-aligned address and lands at offset 8.
`ttl` is one byte at offset 10. One padding byte at offset 11 rounds the whole struct up
to 12 bytes so arrays of it stay aligned. The compiler knows every offset, which is why
the field access is a single constant. A short program that prints
`sizeof(struct packet)`, `offsetof(struct packet, dst)` and `offsetof(struct packet,
ttl)` confirms the numbers from C:

```text
sizeof=12 dst@4 ttl@10
```

The `4` and `10` match the assembly exactly, because they are the same fact.

## An array index is base + index*scale

Indexing computes the offset instead of baking it in. Here is a read of `a[i]`:

```c
int nth(int *a, long i) {
    return a[i];
}
```

```console
$ cy-asm index.c
nth:                                    # @nth
	mov	eax, dword ptr [rdi + 4*rsi]
	ret
```

`a` is the first argument (`rdi`), `i` is the second (`rsi`), and the whole index is one
instruction: `mov eax, dword ptr [rdi + 4*rsi]`. The address is `a + i*4`, because an
`int` is 4 bytes, and x86 can scale the index by 1, 2, 4 or 8 for free inside the
addressing mode. That is the **scale**: the compiler reads the element type's size,
picks the matching scale, and the multiply disappears into the memory operand. If `a`
were a `long *`, the same code would read `[rdi + 8*rsi]`; a `char *` would read
`[rdi + rsi]` with no scale. The C expression `a[i]` is defined to mean `*(a + i)`, and
this is that definition in hardware.

## Why the layout order matters

Because fields are laid out in declaration order, and each is padded up to its
alignment, the order you write a struct's fields changes its size. Put the `char` and
`short` between the two `int`s and the padding moves; put all the wide fields first and
the small ones last, as `packet` does, and you waste the least. The assembly makes the
cost legible: a bigger struct means larger offsets and more bytes moved per copy. The
performance module returns to this when it compares an array of structs with a struct of
arrays, but you can already read the layout straight off the offsets in the disassembly.

```quiz
id: offset-read
question: "You see `movzx eax, byte ptr [rdi + 10]` where `rdi` holds a `struct packet *`. What is being read?"
options:
  - text: The one-byte field at offset 10 (here, ttl), zero-extended into eax.
    correct: true
    why: byte ptr [rdi + 10] is the byte 10 bytes past the base, and movzx zero-extends it; that is ttl.
  - text: The tenth field of the struct.
    why: 10 is a byte offset, not a field index; this struct has four fields.
  - text: Ten bytes starting at the base pointer.
    why: byte ptr means a single byte; the 10 is the offset to it, not a length.
  - text: The address rdi + 10 itself.
    why: The brackets mean a memory read at that address, not the address as a value.
explain: "`byte ptr [rdi + 10]` reads the single byte 10 bytes into the struct, which is `ttl`; `movzx` zero-extends it into `eax`."
```

```quiz
id: trace-scale
question: "A function compiles to `mov rax, qword ptr [rdi + 8*rsi]` then `ret`, with `rdi` an array base and `rsi` an index. What C does this match?"
options:
  - text: "Returning `a[i]` where `a` is a `long *` (or any 8-byte element type)."
    correct: true
    why: The scale 8 and qword load mean 8-byte elements; the address a + i*8 is a[i] for a long array.
  - text: "Returning `a[i]` where `a` is an `int *`."
    why: An int array scales by 4 and loads a dword; the scale 8 and qword here mean 8-byte elements.
  - text: "Returning the address `&a[i]` without reading it."
    why: That would be an lea; the mov with brackets reads the element, so it returns the value.
  - text: "Returning `a[8] + i`."
    why: "`8*rsi` scales the index by the element size; it is not a fixed index of 8."
explain: "Scale 8 and a `qword` load mean 8-byte elements, so `[rdi + 8*rsi]` is `a + i*8`, which is `a[i]` for a `long *`. The element size sets the scale."
```

## Read a field's offset

```task
id: field-offset
title: Read a field by its offset
goal: |
  In `~/lab/c-and-assembly/header`, the `packet` struct is declared in
  `packet.h`, and `packet.c` stubs `dst_of` and `ttl_of` to return `0`.
  Implement them so `dst_of(p)` returns `p->dst` and `ttl_of(p)` returns `p->ttl`.

  The assembly check confirms `ttl` is read from offset 10, the layout the struct's
  padding produces. The stub reads no field at all.
hints:
  - "Each body is a single `return` of a field through the pointer: `p->dst`, `p->ttl`."
  - "Run `cy-asm packet.c` and find `[rdi + 10]`, the byte offset of `ttl`."
folder: /home/learner/lab/c-and-assembly/header
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/header
  cd /home/learner/lab/c-and-assembly/header
  [ -f packet.h ] || cat > packet.h <<'C'
  struct packet { unsigned int src; unsigned int dst; unsigned short len; unsigned char ttl; };
  unsigned int  dst_of(struct packet *p);
  unsigned char ttl_of(struct packet *p);
  C
  [ -f main.c ] || printf '#include "packet.h"\nint main(void){return 0;}\n' > main.c
  [ -f packet.c ] || cat > packet.c <<'C'
  #include "packet.h"
  unsigned int  dst_of(struct packet *p){ (void)p; return 0; }
  unsigned char ttl_of(struct packet *p){ (void)p; return 0; }
  C
checks:
  - name: the fields read correctly
    run: |
      cy-test /home/learner/lab/c-and-assembly/header <<'C'
      #include <cy/assert.h>
      #include "packet.h"
      CY_TEST(fields){ struct packet p = { .src=1, .dst=0xAABB, .len=20, .ttl=64 }; CY_ASSERT_EQ(dst_of(&p), 0xAABB); CY_ASSERT_EQ(ttl_of(&p), 64); }
      C
    expect: ok
  - name: ttl is read from offset 10
    run: cy-asm /home/learner/lab/c-and-assembly/header/packet.c | grep -qE 'rdi \+ 10' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/c-and-assembly/header
  cat > packet.c <<'C'
  #include "packet.h"

  unsigned int dst_of(struct packet *p) {
      return p->dst;
  }

  unsigned char ttl_of(struct packet *p) {
      return p->ttl;
  }
  C
  cy-asm packet.c
```

````mistakes
The offset in the assembly is only "correct" relative to the layout, and the layout is
not the sum of the field sizes. `src` (4) plus `dst` (4) plus `len` (2) plus `ttl` (1)
is 11, but the struct is 12, and `ttl` sits at 10, not 9:

```text
sizeof=12 dst@4 ttl@10
```

The gap is alignment padding: `len` must start on a 2-byte boundary, and the struct is
rounded up so arrays stay aligned. If you ever compute a field's address by hand (adding
up sizes), you will land in the padding and read the wrong bytes. Let the compiler do
it, through the field name, or ask with `offsetof`. The one time the padding bites is a
`__attribute__((packed))` struct, which removes it and can produce a misaligned pointer;
the assembly for that reads bytes one at a time, and it is slower for the trouble.
````
