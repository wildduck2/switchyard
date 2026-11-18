---
id: variables
title: "Variables and the stack"
summary: "Give every local variable a slot in the function's stack frame, and compile reads and assignments as address computations plus loads and stores."
minutes: 28
objectives:
  - Lay out a stack frame by assigning each local an offset from %rbp
  - Separate the address of a variable from its value, and compile reads and assignments with both
  - Explain why the frame is rounded up to a multiple of 16 bytes
sources:
  - title: "Nora Sandler: Writing a C Compiler, part 5 (local variables)"
    url: https://norasandler.com/2018/06/27/Write-a-Compiler-5.html
  - title: "System V AMD64 ABI"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "cppreference: scope"
    url: https://en.cppreference.com/w/c/language/scope
resources:
  - title: "Eli Bendersky: stack frame layout on x86-64"
    url: https://eli.thegreenplace.net/2011/09/06/stack-frame-layout-on-x86-64
    kind: article
    note: The frame this lesson builds, drawn with every offset.
  - title: "Intel SDM, volume 1: procedure calls"
    url: https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html
    kind: reference
    note: What push, pop, call and ret do to the stack pointer, in the manual's own words.
---

So far a program is one expression. Real programs remember things: `int x = 5; x = x + 1;`. This
lesson adds local variables and the statements that use them, and with them the one structure every
function-call story needs, the **stack frame**.

## Where a local lives

A local variable has to live somewhere that is private to one call of one function, so recursion
works and two calls do not share it. The place is the stack. On entry a function reserves a block
of it, its **frame**, and every local gets a fixed distance from a register that points into the
frame. That register is `%rbp`, the **frame pointer**, and the distance is the variable's
**offset**.

```text
  high addresses
  +------------------+
  | return address   |   pushed by the caller's `call`
  +------------------+
  | saved %rbp       |   <- %rbp points here after the prologue
  +------------------+
  | y   at -8(%rbp)  |
  | x   at -16(%rbp) |
  |                  |   <- %rsp points at the bottom of the frame
  +------------------+
  low addresses
```

Two instructions at the top of every function build this, and two at the bottom tear it down:

```text
  push %rbp           save the caller's frame pointer
  mov %rsp, %rbp      our frame starts here
  sub $16, %rsp       make room for the locals
  ...
  mov %rbp, %rsp      throw the locals away
  pop %rbp            restore the caller's frame pointer
  ret
```

The frame pointer does not move while the function runs, even as the expression code pushes and
pops temporaries below `%rsp`, so `-8(%rbp)` names the same variable all through the body.

## Who decides the offsets

Not the code generator: the parser does, because it is the one that sees the declarations. Every
time it reads `int x`, it records a `Var` with a name and puts the variable in a list for the
current function. When the function body ends, it walks the list and assigns offsets, one 8-byte
slot per variable counting down from `%rbp`, and rounds the total up to a multiple of 16:

```c
    int offset = 0;
    struct Var *v = locals;
    while (v) {
        int size = v->ty->size;
        int al = v->ty->align;
        offset = align_to(offset + size, al);
        v->offset = 0 - offset;
        v = v->all;
    }
    fn->stack_size = align_to(offset, 16);
```

So by the time the generator sees a function, every `Var` knows its `offset` and the function
knows its `stack_size`. For now, every variable is an 8-byte slot, whatever the C type says. The
types lesson gives `char` and `int` their real sizes.

The parser also handles **scope**. Two names can mean different variables in different blocks, so
the parser keeps a list of the variables that are visible right now. A block saves the list on entry
and restores it on exit, which hides the inner declarations without forgetting that they need a
slot. That is why `int x = 1; { int x = 2; x = x + 1; } return x;` returns 1: the inner `x` is a
separate slot that was never visible after the brace.

## An address and a value

The new node kinds are `ND_VAR`, a use of a variable, and `ND_ASSIGN`. Both need the idea that
makes C's `=` work: a variable has an **address** and a **value**, and the left of an assignment
wants the address while the right wants the value.

The generator has two entry points. `gen_expr` leaves the *value* of an expression in `%rax`.
`gen_addr` leaves the *address* of one. For a variable the address is a `lea`, "load effective
address", which does the arithmetic of `-8(%rbp)` without reading memory:

```c
void gen_addr(struct Node *n) {
    if (n->kind == ND_VAR) {
        gen_var_addr(n->var);
        return;
    }
    error("this expression has no address");
}

void gen_assign(struct Node *n) {
    gen_addr(n->lhs);
    push();
    gen_expr(n->rhs);
    gen_store();
}
```

A read of `x` is the address followed by a load, and an assignment is the left side's address,
parked on the stack, then the right side's value, then a store through the address. Here is
`int x; x = 3; x = x + 4; return x;`:

```console
$ cat tests/s3-assign.c; ./prog tests/s3-assign.c | head -n -1
// exit: 7
int main() { int x; x = 3; x = x + 4; return x; }
  .globl main
  .text
main:
  push %rbp
  mov %rsp, %rbp
  sub $16, %rsp
  lea -8(%rbp), %rax
  push %rax
  mov $3, %rax
  pop %rdi
  mov %rax, (%rdi)
  lea -8(%rbp), %rax
  push %rax
  mov $4, %rax
  push %rax
  lea -8(%rbp), %rax
  mov (%rax), %rax
  pop %rdi
  add %rdi, %rax
  pop %rdi
  mov %rax, (%rdi)
  lea -8(%rbp), %rax
  mov (%rax), %rax
  jmp .L.return.main
  mov $0, %rax
.L.return.main:
  mov %rbp, %rsp
  pop %rbp
  ret
```

The first three instructions are the prologue, and the `lea -8(%rbp), %rax` is the address of
`x`. Follow the assignment `x = 3`: the address is pushed, the value 3 is loaded, the address is
popped into `%rdi`, and `mov %rax, (%rdi)` stores through it. The parentheses are the key piece
of AT&T syntax: `(%rdi)` means "the memory that `%rdi` points at", so `mov %rax, (%rdi)` is a
store and `mov (%rax), %rax` is a load.

A `return` no longer prints `ret` where it stands. The epilogue is code that every return must
reach, so a `return` becomes a `jmp` to a label at the bottom of the function, and the function
ends with the epilogue. The `mov $0, %rax` before the label is C's rule that reaching the end of
`main` without a return returns 0.

```console
$ sh cc-run.sh tests/s3-assign.c; sh cc-run.sh tests/s3-shadow.c
exit=7
exit=1
```

## The frame size

The compiler reserves 8 bytes per variable and rounds up. Ten variables are 80 bytes, which is
already a multiple of 16:

```console
$ ./prog tests/s3-many.c | grep 'sub \$'
  sub $80, %rsp
```

The rounding is not decoration. The System V ABI says `%rsp` must be a multiple of 16 at every
`call` instruction. When a function is entered the return address has just been pushed, so
`%rsp` is 8 more than a multiple of 16; the `push %rbp` makes it a multiple of 16 again, and
a frame that is itself a multiple of 16 keeps it one. The next lesson depends on it.

## The parts you write

The generator's own code is in `gen.c`. What the frame, the variable's address and the
load and the store look like in assembly is in `vars.c`, which is your file:

```c
#include "cc.h"

void gen_prologue(int size) {
    printf("  push %%rbp\n");
    printf("  mov %%rsp, %%rbp\n");
    printf("  sub $%d, %%rsp\n", size);
}

void gen_epilogue(void) {
    printf("  mov %%rbp, %%rsp\n");
    printf("  pop %%rbp\n");
    printf("  ret\n");
}

void gen_var_addr(struct Var *v) {
    printf("  lea %d(%%rbp), %%rax\n", v->offset);
}

void gen_load(void) {
    printf("  mov (%%rax), %%rax\n");
}

void gen_store(void) {
    pop("%rdi");
    printf("  mov %%rax, (%%rdi)\n");
}
```

`gen_load` assumes the address is in `%rax` and replaces it with the value stored there.
`gen_store` assumes the address was pushed and the value is in `%rax`, so it pops the address into
`%rdi` first. Both use the full 8 bytes, which is correct while every variable is an 8-byte slot.

```quiz
id: vars-lea
question: "What does `lea -8(%rbp), %rax` leave in `%rax`?"
options:
  - "The value stored in the variable at offset -8"
  - text: "The address of that variable, without reading memory"
    correct: true
    why: "lea computes the address -8(%rbp) and stores the result; it never reads the memory it points at."
  - "The offset -8 itself"
  - "The address of the caller's frame"
explain: "`lea` does the address arithmetic of a memory operand and keeps the result. A separate `mov (%rax), %rax` is what loads the value."
```

```quiz
id: vars-frame-16
question: "A function has three 8-byte locals. What does the compiler subtract from `%rsp` in the prologue?"
options:
  - "24"
  - text: "32"
    correct: true
    why: "Three slots are 24 bytes, rounded up to the next multiple of 16."
  - "16"
  - "0, because the pushes make room automatically"
explain: "The frame is rounded up to a multiple of 16 so that %rsp is aligned for any call the function makes."
```

```quiz
id: vars-trace-scope
question: "What does `int main() { int x = 1; { int x = 2; x = x + 1; } return x; }` exit with?"
options:
  - "3"
  - "2"
  - text: "1"
    correct: true
    why: "The inner x is a different variable in a different slot. The assignment changes it, and it is out of scope at the return."
  - "It does not compile because x is declared twice"
explain: "Each block has its own scope. The inner declaration hides the outer x until the closing brace, so the return reads the outer x, which was never changed."
```

## Write the stack frame code

```task
id: stack-frame
title: Build the frame and read and write variables
goal: |
  In `~/lab/project-compiler/cc`, the parser assigns offsets and the generator walks variable
  nodes, but the file that knows what a frame looks like, `vars.c`, is a stub. Write its five
  functions:

  - `gen_prologue(size)`: `push %rbp`, `mov %rsp, %rbp`, then `sub $size, %rsp`;
  - `gen_epilogue()`: `mov %rbp, %rsp`, `pop %rbp`, `ret`;
  - `gen_var_addr(v)`: put the address of the variable in `%rax` with `lea offset(%rbp), %rax`,
    reading the offset from `v->offset`;
  - `gen_load()`: replace the address in `%rax` with the 8-byte value it points at;
  - `gen_store()`: pop the address into `%rdi` and store `%rax` there.

  Then `sh cc-run.sh tests/s3-assign.c` should print `exit=7`.
hints:
  - "The offset is negative already, so the operand is `%d(%%rbp)` with `v->offset`, giving `-8(%rbp)`."
  - "A load is `mov (%rax), %rax` and a store is `mov %rax, (%rdi)` after `pop %rdi`."
  - "`pop(\"%rdi\")` is the generator's own helper: it prints the instruction and keeps the depth count."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/variables.sh
  prepare_variables
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Locals can be declared, assigned and read
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s3-simple.c && sh cc-run.sh tests/s3-assign.c && sh cc-run.sh tests/s3-two.c && sh cc-run.sh tests/s3-chain.c
    expect: "exit=5\nexit=7\nexit=14\nexit=9"
  - name: Blocks scope their variables
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s3-block.c && sh cc-run.sh tests/s3-shadow.c
    expect: "exit=3\nexit=1"
  - name: Ten variables take an 80 byte frame
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && ./prog tests/s3-many.c | grep -c 'sub \$80, %rsp' && sh cc-run.sh tests/s3-many.c
    expect: "1\nexit=55"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > vars.c <<'C'
  #include "cc.h"

  void gen_prologue(int size) {
      printf("  push %%rbp\n");
      printf("  mov %%rsp, %%rbp\n");
      printf("  sub $%d, %%rsp\n", size);
  }

  void gen_epilogue(void) {
      printf("  mov %%rbp, %%rsp\n");
      printf("  pop %%rbp\n");
      printf("  ret\n");
  }

  void gen_var_addr(struct Var *v) {
      printf("  lea %d(%%rbp), %%rax\n", v->offset);
  }

  void gen_load(void) {
      printf("  mov (%%rax), %%rax\n");
  }

  void gen_store(void) {
      pop("%rdi");
      printf("  mov %%rax, (%%rdi)\n");
  }
  C
  cy-build .
  sh cc-run.sh tests/s3-assign.c
```

## When it goes wrong

````mistakes
**A variable the parser never saw.** The parser looks every name up in the variables it has
recorded, and stops at one it cannot find:

```console
$ printf 'int main() { return y; }\n' > undef.c; ./prog undef.c; echo status=$?
cc: line 1: undefined variable 'y'
status=1
```

This is the compiler's own message, and the same check is what gives you `undeclared identifier`
from gcc. The parser has to do it, because the generator only sees `Var` pointers and would
have no name left to complain about.

**Memory to memory.** x86 has no instruction that moves from one memory location to another,
so a store that tries to take its value from memory directly is rejected by the assembler,
which is why every value goes through `%rax` here:

```console
$ printf '  .globl main\n  .text\nmain:\n  push %%rbp\n  mov %%rsp, %%rbp\n  mov -8(%%rbp), -16(%%rbp)\n  ret\n' > mm.s && as mm.s -o mm.o
mm.s: Assembler messages:
mm.s:6: Error: operand type mismatch for `mov'
```

`operand type mismatch for `mov'` is the assembler's wording for "this combination of operand
kinds does not exist". Load into a register first, then store.
````
