---
id: pointers-and-arrays
title: "Pointers and arrays"
summary: "Add types to the tree, then compile address-of, dereference and indexing, and make pointer arithmetic scale by the size of what is pointed at."
minutes: 30
objectives:
  - Give every expression a type, and use it to scale pointer arithmetic
  - Compile & and * as address and load, and an array as a block of slots that decays to its address
  - Explain why a[i] and *(a + i) are the same expression to the compiler
sources:
  - title: "cppreference: pointer arithmetic and array-to-pointer conversion"
    url: https://en.cppreference.com/w/c/language/operator_arithmetic
  - title: "cppreference: array declaration"
    url: https://en.cppreference.com/w/c/language/array
  - title: "Rui Ueyama: chibicc, adding pointers and arrays"
    url: https://github.com/rui314/chibicc
  - title: "System V AMD64 ABI"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
resources:
  - title: "Expert C Programming: Deep C Secrets"
    url: https://www.oreilly.com/library/view/expert-c-programming/9780132978118/
    kind: book
    note: The classic on why arrays and pointers are almost, but not quite, the same thing.
  - title: "Modern C: pointers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
    kind: book
    note: Pointers and arrays from the language's side, the view this compiler has to implement.
---

`*p = 5` and `a[3]` are the two operations that make C a language for building data
structures. This lesson compiles them. Doing so forces the compiler to learn something it has
avoided so far: every expression has a *type*, and the type decides what the operation means.
`p + 1` adds 1 byte to a `char *` and 8 bytes to a pointer to something that is 8 bytes wide.

## Types in the tree

Until now every value was a 64-bit number. The parser now gives each node a `Type`: a `kind`, a
`size` and, for pointers and arrays, a `base`, the type pointed at or contained.

```c
struct Type {
    int kind;
    int size;
    int align;
    struct Type *base;
    int len;
};
```

There are three kinds so far: `TY_INT`, `TY_PTR` and `TY_ARRAY`. The constructors are small:
`pointer_to(base)` is an 8-byte pointer whose `base` is the pointee, and `array_of(base, len)` is
`len` elements of `base`, so its size is the base size times `len`. A parsed declaration like
`int *p[2]` is built from the outside in with these two, and `sizeof` reads a node's type and
the parser folds its size into a plain number.

One honest limitation: in this lesson an `int` is still an 8-byte slot, the same as a pointer.
The next lesson makes it 4 bytes and adds `char` and `long`. Pointer arithmetic below is written
against `base->size`, never against the number 8, so it will not need to change.

```quiz
id: ptr-sizeof
question: "In this lesson's compiler an `int` is 8 bytes. What does `sizeof(a)` give for `int a[3];`?"
options:
  - "3"
  - "12"
  - text: "24"
    correct: true
    why: "An array's size is the size of its base type times its length: 8 * 3."
  - "8"
explain: "`array_of(base, len)` sets size to `base->size * len`. With 8-byte ints that is 24. The next lesson makes ints 4 bytes and it becomes 12."
```

## Address-of and dereference

`&x` is an address, which `gen_addr` already computes. `*p` is the opposite: the pointer's *value*
is the address of the thing. So the generator needs no new instruction for either:

```c
void gen_addr(struct Node *n) {
    if (n->kind == ND_VAR) {
        gen_var_addr(n->var);
        return;
    }
    if (n->kind == ND_DEREF) {
        gen_expr(n->lhs);
        return;
    }
    error("this expression has no address");
}
```

`gen_addr` of a dereference is just `gen_expr` of the pointer, and `ND_ADDR` is just `gen_addr` of its
operand. A write through a pointer, `*p = 5`, is an assignment whose left side is a dereference:
the address is the pointer's value, and the store is the one the last lesson wrote.

An array is where the type matters. `int a[3]` takes three slots in the frame, and the name `a`
stands for the first of them. Reading `a` does *not* load anything: an array's value is its
address, and the generator skips the load for any node whose type is an array. This is
*array-to-pointer decay*, and it is the reason `int *p = a;` needs no cast:

```c
    if (n->kind == ND_VAR) {
        gen_var_addr(n->var);
        return;
    }
```

## Pointer arithmetic is scaled

`p + 1` does not add 1 to the address. It adds the size of what `p` points at, so that `p`
steps from one element to the next. C hides the multiplication; the compiler has to put it back.
The rule has three cases, and it is the code you write in this lesson:

```text
  int + int        plain addition
  pointer + int    the int is multiplied by the size of the pointee, then added
  pointer - pointer   the byte difference is divided by the size of the pointee
```

Indexing falls out of it. The parser turns `a[i]` into `*(a + i)`: it calls `new_add` on the array
and the index, then wraps the result in a dereference. The same function that scales `p + 1`
scales `a[1]`, which is why `1[a]` is as legal as `a[1]`: addition does not care about order.

For `int a[2]; a[1] = 7; return a[1];` the compiler prints:

```console
$ cat tests/s6-small.c; ./prog tests/s6-small.c | sed -n 4,40p
// exit: 7
int main() { int a[2]; a[1] = 7; return a[1]; }
  push %rbp
  mov %rsp, %rbp
  sub $16, %rsp
  mov $8, %rax
  push %rax
  mov $1, %rax
  pop %rdi
  imul %rdi, %rax
  push %rax
  lea -16(%rbp), %rax
  pop %rdi
  add %rdi, %rax
  push %rax
  mov $7, %rax
  pop %rdi
  mov %rax, (%rdi)
  mov $8, %rax
  push %rax
  mov $1, %rax
  pop %rdi
  imul %rdi, %rax
  push %rax
  lea -16(%rbp), %rax
  pop %rdi
  add %rdi, %rax
  mov (%rax), %rax
  jmp .L.return.main
  mov $0, %rax
.L.return.main:
  mov %rbp, %rsp
  pop %rbp
  ret
  .section .note.GNU-stack,"",@progbits
```

Look at `a[1] = 7`. The `mov $8` and the `imul` are the scaling, the element size times the
index 1. The `lea -16(%rbp)` is the array's address, the `add` makes the element's address, and the
final `mov %rax, (%rdi)` stores 7 there. Reading `a[1]` repeats the address and loads it. There is
no array in the machine code, only an address computed three times.

```console
$ sh cc-run.sh tests/s6-small.c; sh cc-run.sh tests/s6-ptrarith.c; sh cc-run.sh tests/s6-swap.c; sh cc-run.sh tests/s6-ptrdiff.c; sh cc-run.sh tests/s6-sumarr.c; cat tests/s6-only-sizeof.c; sh cc-run.sh tests/s6-only-sizeof.c
exit=7
exit=20
exit=7
exit=2
exit=15
// exit: 24
int main() { int a[3]; return sizeof(a); }
exit=24
```

Those are an array and a pointer through an index, `*(p + 1)`, a function that swaps through two
pointers, a pointer difference, a sum over a loop, and a `sizeof`. Every one is the same few
patterns.

## What the scale is for

Leave the multiplication out and it still compiles. Nothing in the assembler knows what an `int`
is. Here are two stores that should land in different elements, `a[0] = 1` and `a[1] = 2`, with
the scale replaced by 1:

```console
$ cat tests/s6-scale.c; sh cc-run.sh tests/s6-scale.c
// exit: 20
int main() { int a[2]; a[0] = 1; a[1] = 2; if (a[0] == 1) return 20; return 99; }
exit=20
```

```console
$ ./bad/prog tests/s6-scale.c > ns.s && x86_64-linux-gnu-gcc ns.s -o ns && cy-x86 ./ns; echo $?
99
```

The correct compiler exits 20 and the broken one exits 99. The second store overwrote seven bytes
of the first element, so `a[0]` no longer equals 1. The program is wrong, nothing crashed, and no
tool reports it.

```quiz
id: ptr-trace-add
question: "With 8-byte ints, `int a[4]; int *p = a;` then `p + 3` is the address of `a` plus how many bytes?"
options:
  - "3"
  - "12"
  - text: "24"
    correct: true
    why: "The index 3 is multiplied by the pointee's size, 8, before the addition."
  - "32"
explain: "Pointer addition scales by `lhs->ty->base->size`. Three elements of 8 bytes is 24 bytes."
```

```quiz
id: ptr-index-equiv
question: "How does the parser compile `a[i]`?"
options:
  - "As a separate node kind with its own code in the generator"
  - text: "As `*(a + i)`: a `new_add` of the two operands under a dereference"
    correct: true
    why: "Indexing is defined as pointer addition plus dereference, so the compiler reuses both."
  - "As a loop that walks i elements from the start"
  - "As `a + i` without a dereference, since arrays have no values"
explain: "The language defines `a[i]` as `*(a + i)`. The parser builds exactly that tree, so no new code is needed in the generator."
```

```quiz
id: ptr-diff
question: "`int a[4]; int *p = &a[3]; int *q = &a[1];` What is `p - q` with this compiler's rules?"
options:
  - "16, the difference in bytes"
  - text: "2, the difference in elements"
    correct: true
    why: "The byte difference is divided by the size of the pointee, which turns it into a count of elements."
  - "A compile error, because pointers cannot be subtracted"
  - "-2"
explain: "Subtracting two pointers into the same array gives the number of elements between them, so `new_sub` divides the byte difference by the element size."
```

## Write pointer arithmetic

```task
id: pointer-arithmetic
title: Scale pointer addition and subtraction
goal: |
  In `~/lab/project-compiler/cc`, the parser knows types, `&`, `*`, `[]` and `sizeof`, and the
  generator knows how to load through a pointer, but `ptr.c` is a stub: `new_add` and `new_sub`
  build plain integer nodes, so `*(p + 1)` fails to compile. Write both:

  - `new_add(lhs, rhs)`: two integers add as before (`is_integer(ty)` tells an integer from a
    pointer); two pointers are an error; for a pointer and an integer, swap them if the pointer
    is on the right, multiply the integer by `new_num(size)` where `size` is the pointed-at type's
    size (`ptr->ty->base->size`), add, and give the result the pointer's type with
    `pointer_to(base)`;
  - `new_sub(lhs, rhs)`: two integers subtract; pointer minus integer scales and keeps the
    pointer type; pointer minus pointer subtracts and divides by the element size, as an int.

  An array counts as a pointer here: `has_base(ty)` is true for both. Test with
  `sh cc-run.sh tests/s6-scale.c`, which should print `exit=20`.
hints:
  - "Build nodes with `new_binary(ND_MUL, ...)` and `new_binary(ND_ADD, ...)`, then set the result's `ty` field yourself."
  - "`error(\"...\")` prints a message and exits. Follow it with `return NULL;` where a function must return."
  - "For `p - q` build the subtraction, give it an int type with `type_int()`, and wrap it in `new_binary(ND_DIV, ..., new_num(size))`."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/pointers-and-arrays.sh
  prepare_pointers_and_arrays
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Indexing and pointer addition scale by the element size
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s6-small.c && sh cc-run.sh tests/s6-scale.c && sh cc-run.sh tests/s6-ptrarith.c && sh cc-run.sh tests/s6-idxptr.c
    expect: "exit=7\nexit=20\nexit=20\nexit=30"
  - name: Pointer difference counts elements, and an int can be on either side
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s6-ptrdiff.c && sh cc-run.sh tests/s6-intplusptr.c && sh cc-run.sh tests/s6-2d.c
    expect: "exit=2\nexit=3\nexit=11"
  - name: Arrays work through functions and loops
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s6-sumarr.c && sh cc-run.sh tests/s6-swap.c && sh cc-run.sh tests/s6-ptrcmp.c
    expect: "exit=15\nexit=7\nexit=1"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > ptr.c <<'C'
  #include "cc.h"

  struct Node *new_add(struct Node *lhs, struct Node *rhs) {
      if (is_integer(lhs->ty) && is_integer(rhs->ty))
          return new_binary(ND_ADD, lhs, rhs);
      if (has_base(lhs->ty) && has_base(rhs->ty))
          error("cannot add two pointers");
      if (!has_base(lhs->ty)) {
          struct Node *t = lhs;
          lhs = rhs;
          rhs = t;
      }
      rhs = new_binary(ND_MUL, rhs, new_num(lhs->ty->base->size));
      struct Node *n = new_binary(ND_ADD, lhs, rhs);
      n->ty = pointer_to(lhs->ty->base);
      return n;
  }

  struct Node *new_sub(struct Node *lhs, struct Node *rhs) {
      if (is_integer(lhs->ty) && is_integer(rhs->ty))
          return new_binary(ND_SUB, lhs, rhs);
      if (has_base(lhs->ty) && is_integer(rhs->ty)) {
          rhs = new_binary(ND_MUL, rhs, new_num(lhs->ty->base->size));
          struct Node *n = new_binary(ND_SUB, lhs, rhs);
          n->ty = pointer_to(lhs->ty->base);
          return n;
      }
      if (has_base(lhs->ty) && has_base(rhs->ty)) {
          struct Node *n = new_binary(ND_SUB, lhs, rhs);
          n->ty = type_int();
          return new_binary(ND_DIV, n, new_num(lhs->ty->base->size));
      }
      error("invalid operands to binary -");
      return NULL;
  }
  C
  cy-build .
  sh cc-run.sh tests/s6-scale.c
```

## When it goes wrong

````mistakes
Dereferencing a value that is not a pointer. The compiler knows the type of `x`, so it can
refuse `*x` before generating anything:

```console
$ printf 'int main() { int x = 3; return *x; }\n' > di.c; ./prog di.c; printf 'int main() { int a[2]; int *p = a; return p + p; }\n' > pp.c; ./prog pp.c
cc: cannot dereference a value that is not a pointer
cc: cannot add two pointers
```

Both lines are the compiler's own messages. gcc says `invalid type argument of unary '*'` and
`invalid operands to binary +`, and for the same reason: the types were checked while the tree
was built. Without the type pass, `*x` would load from the address 3 and crash at run time.

Forgetting the scale. The code is right except for one number, and it produces a program that
runs and is wrong:

```console
$ ./bad/prog tests/s6-scale.c > ns.s && x86_64-linux-gnu-gcc ns.s -o ns && cy-x86 ./ns; echo $?
99
```

When array code gives the wrong answer and never crashes, look at the multiplication in the
generated address arithmetic before anything else.
````
