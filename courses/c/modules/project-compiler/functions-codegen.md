---
id: functions-codegen
title: "Functions"
summary: "Compile function definitions and calls so that your code and the system's libraries agree on where arguments, results and the stack are."
minutes: 30
objectives:
  - Pass arguments in the six System V integer registers and read them back in the callee
  - Keep the stack 16-byte aligned at every call, whatever the call is nested inside
  - Compile recursion and calls into libc without any special case
sources:
  - title: "System V AMD64 ABI: function calling sequence"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "Nora Sandler: Writing a C Compiler, part 9 (functions)"
    url: https://norasandler.com/2018/06/27/Write-a-Compiler-9.html
  - title: "cppreference: function declarations"
    url: https://en.cppreference.com/w/c/language/function_declaration
resources:
  - title: "Agner Fog: calling conventions"
    url: https://www.agner.org/optimize/calling_conventions.pdf
    kind: reference
    note: Every register role in the System V convention in one table.
  - title: "x86-64 ABI quick reference"
    url: https://wiki.osdev.org/System_V_ABI
    kind: guide
    note: A short page with the register table and the alignment rule.
---

A compiler that only compiles `main` can compute but cannot be organized. This lesson adds
function definitions and function calls, and with them the contract from the assembly module, the
*calling convention*: which register carries which argument, where the result comes back, and
what the stack must look like at the moment of the call. Get it exactly right and your code
calls `putchar` and `printf` from the C library, and the library's code calls yours.

## The convention, from both sides

You know the rule: the first six integer or pointer arguments travel in `rdi`, `rsi`, `rdx`,
`rcx`, `r8` and `r9`, in that order, and the result comes back in `rax`. A compiler has to
implement both sides.

```text
 caller                                  callee
 ------                                  ------
 evaluate each argument                  push %rbp / mov %rsp, %rbp
 move them into rdi, rsi, rdx, ...       sub $N, %rsp
 keep %rsp 16-byte aligned               mov %rdi, -16(%rbp)   <- spill the
 call add                                mov %rsi, -8(%rbp)       parameters
 read the result from %rax               ...body...
                                         result in %rax, ret
```

The callee's first job is to copy its parameters out of the registers. A parameter is a local
variable like any other, with an address, and that address must not change when the body calls
another function, which would overwrite `rdi`. So the parser gives every parameter a slot in the
frame, and the prologue stores the registers into those slots. The first six parameters get
their slots; a seventh would need the stack and is not supported in this compiler.

## The caller

The caller evaluates each argument and has to get the values into the registers without one
evaluation destroying another. Argument 2 can contain a call, which will clobber `rdi`. The solution is
the one the expressions use, the stack: evaluate each argument and push it, left to right, then
pop them into the registers in reverse:

```text
  add(1, 2):          mov $1, %rax / push %rax
                      mov $2, %rax / push %rax
                      pop %rsi     (the last argument pushed is the last one)
                      pop %rdi
                      mov $0, %rax
                      call add
```

Here is the whole output for a program that adds one and two through a function:

```console
$ cat tests/s5-call.c; ./prog tests/s5-call.c | head -n -1
// exit: 3
int add(int a, int b) { return a + b; }
int main() { return add(1, 2); }
  .globl main
  .text
main:
  push %rbp
  mov %rsp, %rbp
  sub $0, %rsp
  mov $1, %rax
  push %rax
  mov $2, %rax
  push %rax
  pop %rsi
  pop %rdi
  mov $0, %rax
  call add
  jmp .L.return.main
  mov $0, %rax
.L.return.main:
  mov %rbp, %rsp
  pop %rbp
  ret
  .globl add
  .text
add:
  push %rbp
  mov %rsp, %rbp
  sub $16, %rsp
  mov %rdi, -16(%rbp)
  mov %rsi, -8(%rbp)
  lea -8(%rbp), %rax
  mov (%rax), %rax
  push %rax
  lea -16(%rbp), %rax
  mov (%rax), %rax
  pop %rdi
  add %rdi, %rax
  jmp .L.return.add
.L.return.add:
  mov %rbp, %rsp
  pop %rbp
  ret
```

Read `add` first. It is `a + b` with the parameters spilled into `-16(%rbp)` and `-8(%rbp)`.
Then read `main`'s call: 1 and 2 pushed, popped into `%rsi` and `%rdi`, a `call`, and the result is
already in `%rax` where `jmp .L.return.main` leaves it.

The `mov $0, %rax` before the call is not part of the arguments. A function declared with `...`,
like `printf`, is *variadic*, and the convention says that the caller puts in `%al` the number
of vector registers it used, so the callee can save them. A compiler with no floating point
always has zero. The instruction is harmless for the other calls, so it is there for all of them.

## The stack must be aligned

The ABI says `%rsp` is a multiple of 16 immediately before a `call`. Some library code relies on it:
instructions that move 16 bytes at a time fault on an address that is not aligned. The frame the
last lesson built is a multiple of 16, so a function body starts out aligned. But every `push`
for a temporary or an argument moves `%rsp` by 8, and a call can happen while an odd number of
them is outstanding: `f() + 1` evaluates the `1`, pushes it, and *then* calls `f`.

The generator counts. Each `push` adds one to `depth` and each `pop` takes one away, and at a
call it checks the parity:

```c
int depth_is_odd(void) {
    return depth - depth / 2 * 2;
}
```

If the count is odd, the call is wrapped in `sub $8, %rsp` and `add $8, %rsp`, which moves the
stack by the missing 8 bytes. Whether the alignment is right can be measured with a small C
helper, compiled by gcc, that asks where its own frame is. This program calls it at an odd depth:

```console
$ cd tests/align && cat main.c && x86_64-linux-gnu-gcc -c -O0 -fno-omit-frame-pointer helper.c -o helper.o && ../../prog main.c > a.s && x86_64-linux-gnu-gcc a.s helper.o -o a && cy-x86 ./a; echo $?
// exit: 2
int aligned();
int main() { return aligned() + 1; }
2
```

The `2` means the helper reported an aligned frame (`1 + 1`). Take the padding out and the
same program is wrong:

```console
$ cd tests/align && ../../bad/prog main.c > b.s && x86_64-linux-gnu-gcc b.s helper.o -o b && cy-x86 ./b; echo $?
1
```

That is the exit status `1`: the helper saw a misaligned stack and returned 0. Here it is an
answer that is off by one. With a library function that uses aligned SSE instructions, as some
library functions do, the same bug is a segmentation fault
that appears only for some call sites, one of the hardest bugs a compiler author gets to find.

## Recursion for free

Nothing in the compiler treats a recursive call specially. Each call has its own frame, and the
parameters and locals of different calls are different memory. The parser registers a function
before it reads the body, so the call to `fib` inside `fib` is already known:

```console
$ sh cc-run.sh tests/s5-call.c; sh cc-run.sh tests/s5-fib.c; sh cc-run.sh tests/s5-six.c; sh cc-run.sh tests/s5-putchar.c
exit=3
exit=55
exit=21
Hi
exit=0
```

`fib(10)` is 55, six arguments sum to 21, and `putchar` is a call into the C library with nothing
different from a call to your own function, except that the program has to declare it:
`int putchar(int c);` is a *prototype*, a declaration with no body, which the parser reads and
registers without emitting any code.

## The code you write

The three pieces are the argument registers, the callee's spill, and the call. The registers are a
plain lookup. The spill walks the parameters and stores each register at the offset the parser
gave it:

```c
#include "cc.h"

char *argreg(int i) {
    if (i == 0)
        return "%rdi";
    if (i == 1)
        return "%rsi";
    if (i == 2)
        return "%rdx";
    if (i == 3)
        return "%rcx";
    if (i == 4)
        return "%r8";
    return "%r9";
}

void gen_params(struct Function *fn) {
    int i = 0;
    while (i < fn->nparams) {
        printf("  mov %s, %d(%%rbp)\n", argreg(i), fn->params[i]->offset);
        i = i + 1;
    }
}

void gen_call(struct Node *n) {
    int nargs = 0;
    struct Node *a = n->args;
    while (a) {
        gen_expr(a);
        push();
        nargs = nargs + 1;
        a = a->next;
    }
    if (nargs > 6)
        error("calls with more than 6 arguments are not supported");
    int i = nargs - 1;
    while (i >= 0) {
        pop(argreg(i));
        i = i - 1;
    }
    int pad = depth_is_odd();
    if (pad)
        printf("  sub $8, %%rsp\n");
    printf("  mov $0, %%rax\n");
    printf("  call %s\n", n->name);
    if (pad)
        printf("  add $8, %%rsp\n");
}
```

`gen_call` pushes every argument, checks that there are not more than six, pops them in reverse,
and decides about the padding after the pops, because by then `depth` is back to what it was
outside the call.

```quiz
id: call-which-register
question: "A call `f(10, 20, 30)` is compiled. In which register does the callee find 20?"
options:
  - "%rdi"
  - text: "%rsi"
    correct: true
    why: "The second integer argument is in rsi, and rdi has the first, rdx the third."
  - "%rdx"
  - "On the stack, at the top"
explain: "The order is rdi, rsi, rdx, rcx, r8, r9. The second argument is therefore in rsi."
```

```quiz
id: call-variadic-al
question: "Why does the compiler emit `mov $0, %rax` right before every `call`, even a call to a function with fixed arguments?"
options:
  - "To clear the return value of the previous call"
  - text: "A variadic callee such as printf reads %al as the number of vector registers used. Zero is correct for integer-only arguments"
    correct: true
    why: "The convention requires it for variadic functions, and it costs one instruction everywhere else."
  - "To align the stack"
  - "Because `call` requires %rax to be zero"
explain: "The caller of a variadic function sets %al to an upper bound of the vector registers in use. Without floating point it is always zero, so the compiler sets it for every call."
```

```quiz
id: call-pad
question: "The generator is about to emit a `call` and its `depth` is 3. What does it print around the call?"
options:
  - "Nothing, because 3 pushes keep the stack aligned"
  - text: "`sub $8, %rsp` before and `add $8, %rsp` after"
    correct: true
    why: "Three outstanding 8-byte pushes leave %rsp off by 8, so the call gets 8 bytes of padding."
  - "`sub $16, %rsp` before and `add $16, %rsp` after"
  - "`push %rax` before and `pop %rax` after"
explain: "An odd depth means the stack is 8 bytes away from a multiple of 16. The compiler moves it by exactly 8, for the duration of the call."
```

## Write the calls

```task
id: calls
title: Compile function calls and parameters
goal: |
  In `~/lab/project-compiler/cc`, the parser reads definitions, prototypes and calls, and
  `gen_stmt`, `gen_function` and `gen_expr` already hand them over. `call.c` is a stub. Write it:

  - `argreg(i)` returns the register for argument `i`: `%rdi`, `%rsi`, `%rdx`, `%rcx`, `%r8`,
    `%r9`;
  - `gen_params(fn)` stores each of the `fn->nparams` parameters register into its slot:
    `mov REG, offset(%rbp)`, with the offset from `fn->params[i]->offset`;
  - `gen_call(n)` evaluates each of `n->args` (linked through `next`) and pushes it, refuses more
    than 6 with `error(...)`, pops them into the registers in reverse order, sets `%rax` to 0,
    pads the stack when `depth_is_odd()` is true, emits `call NAME` with `n->name`, and removes
    the padding.

  Test with `sh cc-run.sh tests/s5-fib.c`, which should print `exit=55`.
hints:
  - "Push the arguments left to right, then pop from the last one down to the first: `i = nargs - 1; while (i >= 0) { pop(argreg(i)); ... }`."
  - "`pop(\"%rsi\")` keeps the generator's depth count in step. Printing `pop` yourself would not."
  - "Decide on the padding after the pops, when `depth` is back to its value outside the call."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/functions-codegen.sh
  prepare_functions_codegen
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Calls pass arguments and return results
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s5-call.c && sh cc-run.sh tests/s5-argorder.c && sh cc-run.sh tests/s5-six.c && sh cc-run.sh tests/s5-nestedcall.c
    expect: "exit=3\nexit=7\nexit=21\nexit=10"
  - name: Recursion and prototypes work
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s5-fib.c && sh cc-run.sh tests/s5-fact.c && sh cc-run.sh tests/s5-proto.c
    expect: "exit=55\nexit=120\nexit=9"
  - name: The C library can be called
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s5-putchar.c
    expect: "Hi\nexit=0"
  - name: The stack is aligned at a call made while a value is pushed
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && cd tests/align && x86_64-linux-gnu-gcc -c -O0 -fno-omit-frame-pointer helper.c -o helper.o && ../../prog main.c > a.s && x86_64-linux-gnu-gcc a.s helper.o -o a && cy-x86 ./a; echo $?
    expect: "2"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > call.c <<'C'
  #include "cc.h"

  char *argreg(int i) {
      if (i == 0)
          return "%rdi";
      if (i == 1)
          return "%rsi";
      if (i == 2)
          return "%rdx";
      if (i == 3)
          return "%rcx";
      if (i == 4)
          return "%r8";
      return "%r9";
  }

  void gen_params(struct Function *fn) {
      int i = 0;
      while (i < fn->nparams) {
          printf("  mov %s, %d(%%rbp)\n", argreg(i), fn->params[i]->offset);
          i = i + 1;
      }
  }

  void gen_call(struct Node *n) {
      int nargs = 0;
      struct Node *a = n->args;
      while (a) {
          gen_expr(a);
          push();
          nargs = nargs + 1;
          a = a->next;
      }
      if (nargs > 6)
          error("calls with more than 6 arguments are not supported");
      int i = nargs - 1;
      while (i >= 0) {
          pop(argreg(i));
          i = i - 1;
      }
      int pad = depth_is_odd();
      if (pad)
          printf("  sub $8, %%rsp\n");
      printf("  mov $0, %%rax\n");
      printf("  call %s\n", n->name);
      if (pad)
          printf("  add $8, %%rsp\n");
  }
  C
  cy-build .
  sh cc-run.sh tests/s5-fib.c
```

## When it goes wrong

````mistakes
A function that is declared and never defined. A prototype promises a function; the compiler
believes it and emits a `call`. Only the linker can see that no file provides the body:

```console
$ printf 'int sq(int x);\nint main() { return sq(3); }\n' > nodef.c && ./prog nodef.c > nodef.s && x86_64-linux-gnu-as nodef.s -o nodef.o && x86_64-linux-gnu-gcc nodef.o -o nodef
/usr/bin/x86_64-linux-gnu-ld.bfd: nodef.o: in function `main':
(.text+0x19): undefined reference to `sq'
collect2: error: ld returned 1 exit status
```

`undefined reference to `sq'` names the symbol, and `in function `main'` names the caller.
This is also what you get from a typo in a function name that the declaration happened to match.

More arguments than registers. Past the sixth, System V puts arguments on the stack in a
layout this compiler does not implement, so it says so instead of generating wrong code:

```console
$ printf 'int f(int a, int b, int c, int d, int e, int f, int g);\nint main() { return f(1, 2, 3, 4, 5, 6, 7); }\n' > seven.c && ./prog seven.c; echo status=$?
cc: line 1: more than 6 parameters are not supported
status=1
```

The error is the compiler's own, raised by the parser when it reads a seventh parameter.
````
