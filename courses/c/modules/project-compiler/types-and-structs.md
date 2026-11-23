---
id: types-and-structs
title: "Types and structs"
summary: "Give char, int and long their real sizes, load and store each at its own width, lay out a struct with padding, and add globals and string literals."
minutes: 32
objectives:
  - Load and store values at the width and signedness of their type
  - Lay out a struct by alignment, and compute its size and the offset of each member
  - Compile member access, sizeof, global variables and string literals
sources:
  - title: "System V AMD64 ABI: data types and alignment"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "cppreference: struct declaration"
    url: https://en.cppreference.com/w/c/language/struct
  - title: "cppreference: sizeof operator"
    url: https://en.cppreference.com/w/c/language/sizeof
  - title: "N3220: C2y working draft, 6.7.3.2 structure and union specifiers"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Data structure alignment"
    url: https://en.wikipedia.org/wiki/Data_structure_alignment
    kind: article
    note: The padding and tail-padding rules this lesson implements, with worked examples.
  - title: "Intel SDM: MOVSX and MOVZX"
    url: https://www.felixcloutier.com/x86/movsx:movsxd
    kind: reference
    note: The sign-extending loads the generator uses for char and int.
---

The compiler has treated every value as a 64-bit slot. That is enough to write loops and
recursion and not enough to write real C, where `char` is a byte, `int` is four, and a `struct`
packs several different widths into one object. This lesson makes the types real. It also adds the
two things that need them most: *globals*, variables that live in the data section, and
*string literals*.

## Sizes change what a load means

From now on `char` is 1 byte, `int` is 4, `long` and every pointer are 8, and `void` exists for
functions that return nothing and for `void *`. The parser already knows all of this, and it
gives the types their sizes in one place:

```c
#include "cc.h"

struct Type *new_type(int kind, int size, int align) {
    struct Type *ty = calloc(1, sizeof(struct Type));
    ty->kind = kind;
    ty->size = size;
    ty->align = align;
    return ty;
}

struct Type *type_int(void) {
    return new_type(TY_INT, 4, 4);
}

struct Type *type_char(void) {
    return new_type(TY_CHAR, 1, 1);
}

struct Type *type_long(void) {
    return new_type(TY_LONG, 8, 8);
}

struct Type *type_void(void) {
    return new_type(TY_VOID, 1, 1);
}

struct Type *pointer_to(struct Type *base) {
    struct Type *ty = new_type(TY_PTR, 8, 8);
    ty->base = base;
    return ty;
}

struct Type *array_of(struct Type *base, int len) {
    struct Type *ty = new_type(TY_ARRAY, base->size * len, base->align);
    ty->base = base;
    ty->len = len;
    return ty;
}

int has_base(struct Type *ty) {
    return ty->kind == TY_PTR || ty->kind == TY_ARRAY;
}

int is_integer(struct Type *ty) {
    return ty->kind == TY_INT || ty->kind == TY_CHAR || ty->kind == TY_LONG;
}

struct Type *arith_type(struct Type *a, struct Type *b) {
    if (a->size == 8 || b->size == 8)
        return type_long();
    return type_int();
}
```

A value in a 4-byte slot cannot be read with an 8-byte `mov`, which would read the neighbour too.
It needs an instruction that reads 4 bytes and fills the rest of `%rax` with something sensible.
Which something is decided by the type's *signedness*: `char` and `int` are signed in this
compiler, so a loaded value is *sign-extended*, with the top bit copied through the rest of the
register.

```text
  size   load into %rax        store from %rax
  1      movsbq (%rax), %rax   mov %al, (%rdi)
  4      movslq (%rax), %rax   mov %eax, (%rdi)
  8      mov    (%rax), %rax   mov %rax, (%rdi)
```

The loads are `movsbq`, "move sign-extended byte to quad", and `movslq`, long to quad. The
stores need no extension: they write the low part of the register and leave the rest of memory
alone. Arrays and structs are not loaded at all; their value is their address, as arrays were in the
last lesson.

```console
$ cat tests/s7-charsign.c; ./prog tests/s7-charsign.c | grep -E 'mov(sb|sl)?q|mov %al|mov %eax' ; echo ---; cat tests/s7-intwrap.c; ./prog tests/s7-intwrap.c | grep -E 'movslq|mov %eax'
// exit: 1
int main() { char c = 200; return c < 0; }
  mov %al, (%rdi)
  movsbq (%rax), %rax
---
// exit: 1
int main() { int x = 2147483647; x = x + 1; return x < 0; }
  mov %eax, (%rdi)
  movslq (%rax), %rax
  mov %eax, (%rdi)
  movslq (%rax), %rax
```

The first program stores 200 into a `char`, which keeps only the low byte, `0xc8`. Loading it
back with `movsbq` extends the sign bit, so `c < 0` is true. The second adds 1 to the largest
`int`: the store writes 4 bytes, the carry has nowhere to go, and `movslq` reads it back as a
negative number. In C this one is undefined behavior; the compiler simply does what the hardware
does.

A call returns its result in `%rax` too, but a function that returns an `int` only promises the low
32 bits. So after a `call` the generator sign-extends according to the callee's return type,
`movslq %eax, %rax` for `int`, and a negative result stays negative.

## Struct layout

A struct is a list of members, each with a type, and the compiler's job is to give each member an
*offset*. The rule is the ABI's: a member of size n must start at a multiple of its alignment, so
the compiler skips padding bytes where necessary; and the struct's own alignment is the largest of
its members', with its size rounded up to that, so that an array of structs keeps every element
aligned.

```text
  struct B { char c; int i; char d; };

  offset  0    1  2  3   4  5  6  7   8    9 10 11
        +----+--------------+-----------+----+--------+
        | c  |   padding    |     i     | d  | padding|
        +----+--------------+-----------+----+--------+
   size 12, alignment 4
```

`c` takes one byte at 0. `i` needs a multiple of 4, so bytes 1 to 3 are padding and `i` starts at
4. `d` follows at 8, and the whole struct is rounded up from 9 to 12, a multiple of its alignment 4.
Moving the members around changes the size: `{ int i; char c; char d; }` fits in 8.

The compiler and gcc agree on all of it. Here are three structs, measured by `sizeof` in this
compiler and then in gcc:

```console
$ ./prog tests/demo/sizes.c > sizes.s && x86_64-linux-gnu-gcc sizes.s -o sizes && cy-x86 ./sizes; gcc -w tests/demo/sizes.c -o sizes-gcc && ./sizes-gcc
16 12 8
16 12 8
```

Once every member has an offset, member access is one more address computation. `p.y` is the
address of `p` plus the offset of `y`, and the type is the member's type:

```console
$ cat tests/demo/member.c; ./prog tests/demo/member.c | sed -n 4,28p
struct P { int x; int y; };
int main() { struct P p; p.y = 4; return p.y; }
  push %rbp
  mov %rsp, %rbp
  sub $16, %rsp
  lea -8(%rbp), %rax
  add $4, %rax
  push %rax
  mov $4, %rax
  pop %rdi
  mov %eax, (%rdi)
  lea -8(%rbp), %rax
  add $4, %rax
  movslq (%rax), %rax
  jmp .L.return.main
  mov $0, %rax
.L.return.main:
  mov %rbp, %rsp
  pop %rbp
  ret
  .section .note.GNU-stack,"",@progbits
```

The `add $4, %rax` is the offset of `y`; the store is `mov %eax, (%rdi)` because `y` is an `int`;
and the read is `movslq`. A pointer to a struct reaches a member through `->`, which the parser
rewrites as `(*p).member`: a dereference, then the same offset.

## Globals and strings

A global variable has no frame slot. It lives in the *data section*, at an address the linker
picks, and the generator names it instead of computing an offset. To read an address that is
known only at link time in a position-independent executable, x86-64 uses *RIP-relative
addressing*: `lea g(%rip), %rax` is the address of `g` expressed as a distance from the
instruction pointer, and works wherever the program is loaded:

```console
$ cat tests/demo/global.c; ./prog tests/demo/global.c | head -n 12
int g;
int main() { g = 5; return g; }
  .data
g:
  .zero 4
  .globl main
  .text
main:
  push %rbp
  mov %rsp, %rbp
  sub $0, %rsp
  lea g(%rip), %rax
  push %rax
  mov $5, %rax
```

`.zero 4` reserves four zero bytes. A *string literal* is a global in disguise: the parser
creates an anonymous global named `.L.str.0`, a `char` array with the bytes of the string and a
terminating zero, and the expression `"hi"` is that array, which decays to a pointer:

```console
$ cat tests/demo/string.c; ./prog tests/demo/string.c | head -n 6; sh cc-run.sh tests/demo/string.c; sh cc-run.sh tests/s7-printf.c
int main() { char *s = "hi"; return s[1]; }
  .data
.L.str.0:
  .byte 104
  .byte 105
  .byte 0
  .globl main
exit=105
n=42 s=ok
exit=0
```

`s[1]` is 105, the letter `i`. A call to `printf` with a string argument needs nothing else: the
argument is the address of the literal. This compiler puts strings in the writable data section;
gcc puts them in a read-only one, so writing to a literal works here and crashes there. It is
a difference you should not rely on.

## The parts you write

The type sizes, the parser's struct syntax, globals and strings are done. You write the two small
files that make the sizes mean something. `load.c` is the width of every access:

```c
#include "cc.h"

void load(struct Type *ty) {
    if (ty->kind == TY_ARRAY || ty->kind == TY_STRUCT)
        return;
    if (ty->size == 1)
        printf("  movsbq (%%rax), %%rax\n");
    else if (ty->size == 4)
        printf("  movslq (%%rax), %%rax\n");
    else
        printf("  mov (%%rax), %%rax\n");
}

void store(struct Type *ty) {
    pop("%rdi");
    if (ty->kind == TY_STRUCT)
        error("assigning a whole struct is not supported");
    if (ty->size == 1)
        printf("  mov %%al, (%%rdi)\n");
    else if (ty->size == 4)
        printf("  mov %%eax, (%%rdi)\n");
    else
        printf("  mov %%rax, (%%rdi)\n");
}
```

and `layout.c` places the members of a struct:

```c
#include "cc.h"

int align_to(int n, int align) {
    return (n + align - 1) / align * align;
}

void struct_layout(struct Type *ty) {
    int offset = 0;
    int max_align = 1;
    struct Member *m = ty->members;
    while (m) {
        offset = align_to(offset, m->ty->align);
        m->offset = offset;
        offset = offset + m->ty->size;
        if (m->ty->align > max_align)
            max_align = m->ty->align;
        m = m->next;
    }
    ty->align = max_align;
    ty->size = align_to(offset, max_align);
}
```

`align_to(n, a)` rounds `n` up to the next multiple of `a`; the parser also uses it to lay out
the frame.

```quiz
id: types-sign
question: "`char c = 200;` is stored with `mov %al, (%rdi)` and read with `movsbq (%rax), %rax`. What is `c < 0`?"
options:
  - "0, because 200 is positive"
  - text: "1, because the byte 0xc8 has its top bit set and movsbq extends it as a negative number"
    correct: true
    why: "A signed char holding 0xc8 is -56, and sign-extension keeps that in the 64-bit register."
  - "It depends on the stack"
  - "A compile error: 200 does not fit in a char"
explain: "The store keeps the low byte, 0xc8. Reading it as a signed byte gives -56, which is less than 0."
```

```quiz
id: types-struct-size
question: "`struct S { int i; char c; char d; };` has what size on x86-64?"
options:
  - "6"
  - text: "8"
    correct: true
    why: "i takes 0 to 3, c is at 4, d at 5, and the size is rounded up from 6 to the struct's alignment, 4, which gives 8."
  - "12"
  - "16"
explain: "The members total 6 bytes and the alignment is that of `int`, 4. The size is rounded up to a multiple of it, so 8."
```

```quiz
id: types-struct-trace
question: "For `struct S { char c; long l; };`, at which offset does `l` live, and what is `sizeof(struct S)`?"
options:
  - "Offset 1, size 9"
  - text: "Offset 8, size 16"
    correct: true
    why: "`long` has alignment 8, so seven bytes of padding follow c, and the size is rounded up to a multiple of 8."
  - "Offset 4, size 12"
  - "Offset 8, size 9"
explain: "The member `l` must start on a multiple of 8, which pushes it to offset 8. The struct ends at 16, already a multiple of its alignment."
```

## Write the widths and the layout

```task
id: load-store
title: Load and store at the width of the type
goal: |
  In `~/lab/project-compiler/cc`, the parser knows `char`, `int` and `long`, and `layout.c` is
  finished, but `load.c` reads and writes every value as 8 bytes. Write `load(ty)` and
  `store(ty)`:

  - `load` leaves a value in `%rax` from the address in `%rax`: nothing at all for an array or a
    struct type; `movsbq` for size 1; `movslq` for size 4; `mov` for size 8;
  - `store` pops the address into `%rdi` and writes `%rax` there: `error(...)` for a struct;
    `mov %al` for size 1; `mov %eax` for size 4; `mov %rax` for size 8.

  `ty->kind` is `TY_ARRAY` or `TY_STRUCT` for the two that are not loaded, and `ty->size` is the
  width. Test with `sh cc-run.sh tests/s7-charsign.c`, which should print `exit=1`.
hints:
  - "Use `pop(\"%rdi\")` for the address, so the generator's depth count stays right."
  - "A load of an array type must do nothing: the array's address is already in `%rax`."
  - "The sign extensions are `movsbq (%rax), %rax` and `movslq (%rax), %rax`."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/types-and-structs.sh
  prepare_types_and_structs load.c
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: A char is one signed byte and an int is four
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s7-charsign.c && sh cc-run.sh tests/s7-intwrap.c
    expect: "exit=1\nexit=1"
  - name: Neighbouring chars do not overwrite each other
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s7-chararr.c && sh cc-run.sh tests/s7-charlit.c
    expect: "exit=3\nexit=65"
  - name: sizeof and the library still work with real widths
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s7-printf.c && sh cc-run.sh tests/s7-intneg.c
    expect: "n=42 s=ok\nexit=0\nexit=1"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > load.c <<'C'
  #include "cc.h"

  void load(struct Type *ty) {
      if (ty->kind == TY_ARRAY || ty->kind == TY_STRUCT)
          return;
      if (ty->size == 1)
          printf("  movsbq (%%rax), %%rax\n");
      else if (ty->size == 4)
          printf("  movslq (%%rax), %%rax\n");
      else
          printf("  mov (%%rax), %%rax\n");
  }

  void store(struct Type *ty) {
      pop("%rdi");
      if (ty->kind == TY_STRUCT)
          error("assigning a whole struct is not supported");
      if (ty->size == 1)
          printf("  mov %%al, (%%rdi)\n");
      else if (ty->size == 4)
          printf("  mov %%eax, (%%rdi)\n");
      else
          printf("  mov %%rax, (%%rdi)\n");
  }
  C
  cy-build .
  sh cc-run.sh tests/s7-charsign.c
```

```task
id: struct-layout
title: Lay out a struct
goal: |
  Now the other half. `load.c` is finished and `layout.c` has a correct `align_to` but a
  `struct_layout` that does nothing, so every member sits at offset 0 and every struct has size
  0. Fill in `struct_layout(ty)`: walk `ty->members`; for each member, round the running offset up
  to the member's alignment (`m->ty->align`), record it in `m->offset`, and move past the member's
  size (`m->ty->size`). Track the largest alignment seen. Set `ty->align` to it, and `ty->size`
  to the end offset rounded up to that alignment.

  An empty struct has alignment 1 and size 0. Test with `sh cc-run.sh tests/s7-struct.c`, which
  should print `exit=7`.
hints:
  - "Members are a linked list: `m = ty->members; while (m) { ...; m = m->next; }`."
  - "`align_to(offset, m->ty->align)` rounds the offset up to the member's alignment."
  - "Start `max_align` at 1, so that an empty struct has a valid alignment."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/types-and-structs.sh
  prepare_types_and_structs layout.c
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Members have distinct offsets
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s7-struct.c && sh cc-run.sh tests/s7-structptr.c && sh cc-run.sh tests/s7-offsets.c
    expect: "exit=7\nexit=9\nexit=4"
  - name: Padding and alignment give gcc's sizes
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s7-sizeofstruct.c && sh cc-run.sh tests/s7-sizeofstruct2.c
    expect: "exit=16\nexit=8"
  - name: Linked structs and arrays of structs work
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s7-linked.c && sh cc-run.sh tests/s7-structarr.c
    expect: "exit=6\nexit=8"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > layout.c <<'C'
  #include "cc.h"

  int align_to(int n, int align) {
      return (n + align - 1) / align * align;
  }

  void struct_layout(struct Type *ty) {
      int offset = 0;
      int max_align = 1;
      struct Member *m = ty->members;
      while (m) {
          offset = align_to(offset, m->ty->align);
          m->offset = offset;
          offset = offset + m->ty->size;
          if (m->ty->align > max_align)
              max_align = m->ty->align;
          m = m->next;
      }
      ty->align = max_align;
      ty->size = align_to(offset, max_align);
  }
  C
  cy-build .
  sh cc-run.sh tests/s7-struct.c
```

## When it goes wrong

````mistakes
A member that does not exist. The parser looks the name up in the struct's members and says
what is missing. gcc says the same thing in other words:

```console
$ ./prog tests/demo/nomember.c; echo status=$?
cc: line 2: no such member 'z'
status=1
```

```console
$ gcc -std=c23 -c tests/demo/nomember.c -o /dev/null 2>&1 | grep error
tests/demo/nomember.c:2:27: error: 'struct P' has no member named 'z'
```

Both are caught before a single instruction is generated, because the member's type, and so
the width of the access, would be unknown.

Padding that the compiler forgot. A `struct_layout` that adds the sizes and never aligns puts
`int i` at offset 1 in `struct B`. The program still runs, because x86 permits unaligned loads, and it
disagrees with every library compiled by gcc about where the members are. Passing such a struct
to a library function is the usual place to find out: always check `sizeof` against gcc's, as
above, for the structs that cross a boundary.
````
