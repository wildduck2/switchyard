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
only at compile time. By the time the program runs, a field is a fixed number of bytes
from the start of the struct, and reading `p->dst` is reading a known offset from the
address in a register. Arrays are the same idea with the offset computed from an index.
This lesson shows both, because once you see that field access and indexing are address
arithmetic, the memory layout of your data becomes visible in the assembly.

## A struct is a base and offsets

Take a packet header, four fields of different widths, with two functions that read it,
in `packet.c`:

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
# %bb.0:
	mov	eax, dword ptr [rdi + 4]
	ret
ttl_of:                                 # @ttl_of
# %bb.0:
	movzx	eax, byte ptr [rdi + 10]
	ret
```

The pointer `p` is the first argument, so it is in `rdi`. Reading `p->dst` is
`mov eax, dword ptr [rdi + 4]`, which goes 4 bytes past the base and reads a `dword`, 32
bits. The field name `dst` has become the constant `4`, because `src` occupies bytes 0 to
3 and `dst` begins at byte 4. Reading `p->ttl` is `movzx eax, byte ptr [rdi + 10]`.
`movzx`, "move with zero-extend", loads one byte and clears the upper bits of `eax`, and
the offset is `10`, because `src`, `dst` and `len` fill the first 10 bytes.

Where every byte goes:

```text
offset:  0    1    2    3    4    5    6    7    8    9    10   11
field:  [------ src ------] [------ dst ------] [-- len --][ttl][pad]
```

`len` is a 2-byte `short`, so it needs a 2-byte-aligned address, and offset 8 already is
one. `ttl` is one byte at offset 10. One padding byte at offset 11 rounds the whole struct
up to 12 bytes, a multiple of 4, the alignment of its `unsigned int` fields, so in an
array every element's `src` and `dst` stay aligned. The compiler knows every offset,
which is why the field access is a single constant. `layout.c` asks C for the same
numbers with `sizeof` and `offsetof`, from `<stddef.h>`:

```c
#include <stddef.h>
#include <stdio.h>

struct packet {
    unsigned int   src;
    unsigned int   dst;
    unsigned short len;
    unsigned char  ttl;
};

int main(void) {
    printf("sizeof=%zu dst@%zu ttl@%zu\n", sizeof(struct packet),
           offsetof(struct packet, dst), offsetof(struct packet, ttl));
}
```

```console
$ gcc -std=c23 -Wall -Wextra layout.c -o layout
$ ./layout
sizeof=12 dst@4 ttl@10
```

The `4` and `10` match the assembly exactly, because they are the same fact. Natural
alignment is the same on x86-64 and on Arm, so this program prints the same line on
either host.

## An array index is base + index*scale

Indexing computes the offset instead of baking it in. Here is a read of `a[i]`, in
`index.c`:

```c
int nth(int *a, long i) {
    return a[i];
}
```

```console
$ cy-asm index.c
nth:                                    # @nth
# %bb.0:
	mov	eax, dword ptr [rdi + 4*rsi]
	ret
```

`a` is the first argument, in `rdi`, `i` is the second, in `rsi`, and the whole index is
one instruction, `mov eax, dword ptr [rdi + 4*rsi]`. The address is `a + i*4`, because an
`int` is 4 bytes, and x86 can scale the index by 1, 2, 4 or 8 inside the addressing mode
at no extra cost. That is the *scale*. The compiler reads the element type's size, picks
the matching scale, and the multiply disappears into the memory operand. If `a` were a
`long *`, the same code would read `[rdi + 8*rsi]`, and a `char *` would read
`[rdi + rsi]` with no scale. The C expression `a[i]` is defined to mean `*(a + i)`, and
this is that definition in hardware.

## Why the layout order matters

Because fields are laid out in declaration order, and each starts at an offset that is a
multiple of its alignment, the order you write a struct's fields changes its size. Put
the `char` between the two `int`s and the padding moves inside the struct. Put the wide
fields first and the small ones last, as `packet` does, and you waste the least, as the
Mistakes box shows with numbers. The assembly makes the cost legible, because a bigger
struct means larger offsets and more bytes moved per copy. [[performance]] returns to
this when it compares an array of structs with a struct of arrays, but you can already
read the layout straight off the offsets in the disassembly.

```quiz
id: offset-read
question: "You see `movzx eax, byte ptr [rdi + 10]` where `rdi` holds a `struct packet *`. What is being read?"
options:
  - text: The one-byte field at offset 10, here ttl, zero-extended into eax.
    correct: true
    why: byte ptr [rdi + 10] is the byte 10 bytes past the base, and movzx zero-extends it, so it is ttl.
  - text: The tenth field of the struct.
    why: 10 is a byte offset, not a field index, and this struct has four fields.
  - text: Ten bytes starting at the base pointer.
    why: byte ptr means a single byte, and the 10 is the offset to it, not a length.
  - text: The address rdi + 10 itself.
    why: The brackets mean a memory read at that address, not the address as a value.
explain: "`byte ptr [rdi + 10]` reads the single byte 10 bytes into the struct, which is `ttl`, and `movzx` zero-extends it into `eax`."
```

```quiz
id: trace-scale
question: "A function compiles to `mov rax, qword ptr [rdi + 8*rsi]` then `ret`, with `rdi` an array base and `rsi` an index. What C does this match?"
options:
  - text: "Returning `a[i]` where `a` is a `long *`, or any other 8-byte element type."
    correct: true
    why: The scale 8 and qword load mean 8-byte elements, and the address a + i*8 is a[i] for a long array.
  - text: "Returning `a[i]` where `a` is an `int *`."
    why: An int array scales by 4 and loads a dword, while the scale 8 and qword here mean 8-byte elements.
  - text: "Returning the address `&a[i]` without reading it."
    why: That would be an lea. The mov with brackets reads the element, so it returns the value.
  - text: "Returning `a[8] + i`."
    why: "`8*rsi` scales the index by the element size, and it is not a fixed index of 8."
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

  The assembly check confirms `ttl` is read from offset 10, after the 10 bytes of `src`,
  `dst` and `len`. The stub reads no field at all.
hints:
  - "Each body is a single `return` of a field through the pointer, `p->dst` or `p->ttl`."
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
A struct's size and offsets are not the sum of its field sizes. In `packet`, `src`, `dst`,
`len` and `ttl` add up to 11 bytes, but the struct is 12, because of the padding byte at
the end. Move `ttl` up between `src` and `dst`, as `mixed.c` does, and the padding moves
inside:

```c
#include <stddef.h>
#include <stdio.h>

struct mixed {
    unsigned int   src;
    unsigned char  ttl;
    unsigned int   dst;
    unsigned short len;
};

int main(void) {
    printf("sizeof=%zu ttl@%zu dst@%zu len@%zu\n", sizeof(struct mixed),
           offsetof(struct mixed, ttl), offsetof(struct mixed, dst),
           offsetof(struct mixed, len));
}
```

```console
$ gcc -std=c23 -Wall -Wextra mixed.c -o mixed
$ ./mixed
sizeof=16 ttl@4 dst@8 len@12
```

Adding up sizes puts `dst` at 5, but it is at 8. Three padding bytes after `ttl` move it
to the next multiple of 4, and two more at the end make the struct 16 bytes, four more
than `packet` for the same fields. If you ever compute a field's address by hand, adding
up sizes, you land in the padding and read the wrong bytes. Let the compiler do it,
through the field name, or ask with `offsetof`.

A `[[gnu::packed]]` struct removes the padding, and the cost is misaligned fields. In
`packed.c`:

```c
struct [[gnu::packed]] tight {
    unsigned char ttl;
    unsigned int  dst;
};

unsigned int dst_of(struct tight *p) { return p->dst; }
unsigned int *dst_ptr(struct tight *p) { return &p->dst; }
```

```console
$ cy-asm packed.c
packed.c:7:50: warning: taking address of packed member 'dst' of class or structure 'tight' may result in an unaligned pointer value [-Waddress-of-packed-member]
    7 | unsigned int *dst_ptr(struct tight *p) { return &p->dst; }
      |                                                  ^~~~~~
dst_of:                                 # @dst_of
# %bb.0:
	mov	eax, dword ptr [rdi + 1]
	ret
dst_ptr:                                # @dst_ptr
# %bb.0:
	lea	rax, [rdi + 1]
	ret
1 warning generated.
```

`dst` now sits at offset 1. x86-64 accepts an unaligned load, so reading the field is
still one `mov`, and Arm's `ldur` does the same. The warning is about `dst_ptr`. It hands
out an `unsigned int *` that is not 4-byte aligned, and code that dereferences such a
pointer on a CPU that requires alignment, or that assumes it in vector instructions,
breaks. On those CPUs the compiler reads a packed field one byte at a time.
````
