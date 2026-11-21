---
id: calling-convention
title: The calling convention
summary: "Follow the System V rules that decide which register each argument rides in, where the return value lands, and when an argument spills to the stack."
minutes: 16
objectives:
  - Name the six integer argument registers and the return register in order
  - Trace a call site loading its arguments and reading the result
  - Explain where the seventh argument goes and why
sources:
  - title: "System V x86-64 psABI: parameter passing"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "Effective C, 2nd edition: functions"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "cppreference: function call"
    url: https://en.cppreference.com/w/c/language/operator_other
resources:
  - title: "Agner Fog: calling conventions"
    url: https://www.agner.org/optimize/calling_conventions.pdf
    kind: reference
    note: A careful cross-platform table of which register holds what, worth a bookmark.
---

Nothing in the C language says that the first argument to a function travels in a
particular register. The C *standard* only says the call happens. What makes two
separately compiled files agree on where the arguments are is the *ABI*, the
application binary interface, a contract between the compiler, the library and the
kernel about register use, the stack and sizes. On 64-bit x86 Linux that contract is
the *System V AMD64 psABI*, and this lesson is the one page of it you use constantly.

Knowing the convention turns assembly from noise into a story. The moment you see a
value moved into `rdi`, you know it is about to become somebody's first argument.

## The registers the convention fixes

For integer and pointer arguments, the first six go in these registers, in order:

```text
arg1  arg2  arg3  arg4  arg5  arg6        return
rdi   rsi   rdx   rcx   r8    r9          rax
```

A seventh argument and beyond go on the *stack*, the region of memory that grows
downward and that `rsp`, the stack pointer, points at. The return value comes back in
`rax`. Floating-point arguments and returns use the `xmm` registers instead, which the
optimization lesson shows. Memorize the first row, `rdi, rsi, rdx, rcx, r8, r9` for
arguments and `rax` for the result. Almost every function you disassemble starts by
reading its inputs from exactly those registers.

## Seeing it from the callee

Here is a six-argument function that returns the first plus the last. Put it in
`args.c`:

```c
int pick(int a, int b, int c, int d, int e, int f) {
    return a + f;
}
```

```console
$ cy-asm args.c
pick:                                   # @pick
# %bb.0:
                                        # kill: def $r9d killed $r9d def $r9
                                        # kill: def $edi killed $edi def $rdi
	lea	eax, [rdi + r9]
	ret
```

The compiler never loads `a` or `f` from anywhere. `a` is already in `rdi`, the first
argument, and `f` is already in `r9`, the sixth, so `a + f` is one `lea eax, [rdi + r9]`,
and the result sits in `eax`, the low half of the return register `rax`. The four
middle arguments in `rsi, rdx, rcx, r8` are unused, so they never appear. Reading the
convention backward, you can name every argument from the register it occupies.

## Seeing it from the caller

The other side of the contract is the call site, which must put the arguments where the
callee will look. Put a caller in `caller.c` and compile it at `-O0` so the setup is
explicit:

```c
int pick(int a, int b, int c, int d, int e, int f);

int call(void) {
    return pick(10, 20, 30, 40, 50, 60);
}
```

```console
$ cy-asm caller.c -O0
call:                                   # @call
# %bb.0:
	push	rbp
	mov	rbp, rsp
	mov	edi, 10
	mov	esi, 20
	mov	edx, 30
	mov	ecx, 40
	mov	r8d, 50
	mov	r9d, 60
	call	pick@PLT
	pop	rbp
	ret
```

Read the six `mov` lines top to bottom, `10` into `edi`, `20` into `esi`, `30` into
`edx`, `40` into `ecx`, `50` into `r8d`, `60` into `r9d`. That is the argument order
written out. Then `call pick@PLT` jumps into `pick`. The `@PLT` is how calls to other
object files are routed, which [[linkers-loaders-and-elf]] covers. After `pick` returns, its
result is in `eax`, which is exactly where `call` leaves its own return value, so no
extra move is needed.

## The seventh argument spills

The six registers run out. A seventh integer argument is passed on the stack, and the
callee reads it from there. In `sum7.c`:

```c
long sum7(long a, long b, long c, long d, long e, long f, long g) {
    return a + b + c + d + e + f + g;
}
```

```console
$ cy-asm sum7.c
sum7:                                   # @sum7
# %bb.0:
	add	rsi, rdi
	lea	rax, [rdx + rcx]
	add	rax, rsi
	add	rax, r8
	add	rax, r9
	add	rax, qword ptr [rsp + 8]
	ret
```

The first six arguments are added straight out of `rdi, rsi, rdx, rcx, r8, r9`. The
seventh, `g`, has no register. It is `qword ptr [rsp + 8]`, a 64-bit value read from the
stack just above the return address, and `qword ptr` means "the eight bytes at this
address". The result accumulates in `rax` and returns there. This is why a function with
many parameters is a little slower to call. Past the sixth, each argument becomes a
memory store at the call and a memory load in the callee.

```quiz
id: third-arg
question: You are reading a function and see it use `rdx` before writing to it. Which argument is that?
options:
  - text: The third integer or pointer argument.
    correct: true
    why: System V passes integer arguments in rdi, rsi, rdx, rcx, r8, r9, so rdx is the third.
  - text: The return value.
    why: The return value is rax, not rdx.
  - text: The first argument.
    why: The first integer argument is rdi, and rdx is the third.
  - text: The stack pointer.
    why: The stack pointer is rsp, and rdx is a general-purpose argument register.
explain: Integer and pointer arguments go in rdi, rsi, rdx, rcx, r8, r9 in order, so a read of rdx at the top of a function is the third argument.
```

```quiz
id: trace-return-reg
question: "A function compiles to `mov eax, dword ptr [rdi]` then `ret`. Given the convention, what does it return?"
options:
  - text: The 32-bit integer that the first argument, a pointer in rdi, points at.
    correct: true
    why: rdi is the first argument, dereferencing it loads what it points to, and the value is left in eax for return.
  - text: The address held in the first argument.
    why: That would be `mov eax, edi`. The brackets mean it reads memory at that address.
  - text: Whatever was in rax on entry.
    why: The function overwrites eax with a loaded value before returning, so the entry value is gone.
  - text: Nothing, because the function is void.
    why: It writes the return register eax, so it returns that value.
explain: "`rdi` is the first argument, here a pointer. `[rdi]` reads the int it points to, `mov eax, ...` puts it in the return register, and `ret` hands it back."
```

## Match a register to an argument

```task
id: arg-six
title: Reach the sixth argument
goal: |
  In `~/lab/c-and-assembly/sixargs`, `pick.c` stubs `pick6` to return `0`. Make
  `pick6(a, b, c, d, e, f)` return `a + f`.

  The assembly check confirms the result uses `r9`, the register that carries the
  sixth argument under System V. The stub, returning a constant, never touches it.
hints:
  - "The sixth integer argument arrives in `r9`, and returning `a + f` forces the compiler to read it."
  - "`cy-asm pick.c` should show `r9` in the body once the function does real work."
folder: /home/learner/lab/c-and-assembly/sixargs
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/sixargs
  cd /home/learner/lab/c-and-assembly/sixargs
  [ -f pick.h ] || printf 'int pick6(int a,int b,int c,int d,int e,int f);\n' > pick.h
  [ -f main.c ] || printf '#include "pick.h"\nint main(void){return 0;}\n' > main.c
  [ -f pick.c ] || printf '#include "pick.h"\nint pick6(int a,int b,int c,int d,int e,int f){ (void)a;(void)b;(void)c;(void)d;(void)e;(void)f; return 0; }\n' > pick.c
checks:
  - name: pick6 returns a + f
    run: |
      cy-test /home/learner/lab/c-and-assembly/sixargs <<'C'
      #include <cy/assert.h>
      #include "pick.h"
      CY_TEST(sum){ CY_ASSERT_EQ(pick6(1,2,3,4,5,6), 7); CY_ASSERT_EQ(pick6(10,0,0,0,0,32), 42); }
      C
    expect: ok
  - name: the sixth argument comes from r9
    run: cy-asm /home/learner/lab/c-and-assembly/sixargs/pick.c | grep -qE 'r9' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/c-and-assembly/sixargs
  cat > pick.c <<'C'
  #include "pick.h"

  int pick6(int a, int b, int c, int d, int e, int f) {
      (void)b; (void)c; (void)d; (void)e;
      return a + f;
  }
  C
  cy-asm pick.c
```

````mistakes
The convention is a contract, and the compiler enforces its half when it can see the
declaration. Call `pick6` with the wrong number of arguments, as `m2.c` does, and the
setup never reaches the registers:

```c
int pick6(int a, int b, int c, int d, int e, int f);
int main(void){ return pick6(1,2,3); }
```

```console
$ gcc -std=c23 -Wall m2.c -o prog
m2.c: In function 'main':
m2.c:2:24: error: too few arguments to function 'pick6'; expected 6, have 3
    2 | int main(void){ return pick6(1,2,3); }
      |                        ^~~~~
m2.c:1:5: note: declared here
    1 | int pick6(int a, int b, int c, int d, int e, int f);
      |     ^~~~~
```

That error exists because of the ABI. With three values loaded into `rdi, rsi, rdx`,
the callee would still read `rcx, r8, r9` for arguments four to six and get whatever
junk happened to be there. With the prototype in view, the compiler refuses before
that can happen. The error is the same on any host, so plain `gcc` is fine here. Keep every function's declaration in a header and include it on both sides, so
the compiler checks the contract for you.
````
