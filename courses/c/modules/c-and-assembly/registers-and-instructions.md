---
id: registers-and-instructions
title: Registers and instructions
summary: "Read the x86-64 register file and the handful of instructions that make up most compiler output, with cy-asm for the source view and objdump for the bytes."
minutes: 16
objectives:
  - Name the general-purpose registers and their 32, 16 and 8-bit views
  - Read mov, lea, add, sub, cmp and ret in Intel syntax
  - Turn a C function into assembly with cy-asm and into bytes with objdump
sources:
  - title: "System V x86-64 psABI"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "Modern C, 3rd edition: a first conversation with the machine"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "objdump(1)"
    url: https://man7.org/linux/man-pages/man1/objdump.1.html
resources:
  - title: "x86 and amd64 instruction reference"
    url: https://www.felixcloutier.com/x86/
    kind: reference
    note: One page per instruction, with the exact effect on registers and flags.
  - title: "Compiler Explorer"
    url: https://godbolt.org/
    kind: tool
    note: The same source-to-assembly view in a browser, with the compilers this course pins.
---

Every C function you have written so far ended up as a short list of machine
instructions, and the processor ran them with nothing in between. This module is
about reading that list. You will not write assembly to ship it. You will read it to
know what your C actually costs and what the optimizer did with it. The course ships
one tool for the job, `cy-asm`, which prints the x86-64 assembly for a C file the
same way on every machine, so what you see here is exactly what you will see.

All assembly in this course is *x86-64*, the 64-bit instruction set of most PCs and
servers. Your sandbox may run on an Arm machine instead, such as an Apple Silicon
Mac, and that does not matter here, because `cy-asm` asks clang for x86-64 code
whatever the host is. This module ends with a lesson on the Arm side. The
assembly is written in *Intel syntax*, where the destination comes first,
`mov dst, src`. That is the order `cy-asm` uses. The other common notation, AT&T
syntax, reverses the operands, and you will meet it at the end of this lesson.

## The register file

A **register** is a named slot inside the CPU that holds one 64-bit value and that
instructions read and write directly. There is no faster storage. x86-64 has sixteen
general-purpose registers:

```text
rax rbx rcx rdx        rsi rdi rbp rsp        r8 r9 r10 r11 r12 r13 r14 r15
 |                                 |           |
 result/return              stack pointer      the numbered ones (r8-r15)
```

Each register has smaller views that name its low bytes, left over from the 16-bit
and 32-bit machines x86 grew out of. For `rax`, with bit 63 on the left and bit 0 on
the right, each view is the low end of the one above it:

```text
    63                          31              15      7       0
    +-----------------------------------------------------------+
    |                        rax, 64 bits                       |
                                +-------------------------------+
                                |          eax, 32 bits         |
                                                +---------------+
                                                |  ax, 16 bits  |
                                                        +-------+
                                                        |   al  |
                                                        +-------+
```

Writing `eax`, the 32-bit view, zeroes the top 32 bits of `rax`, while writing `al`, the
8-bit view, leaves the rest alone. That is why you see `eax` everywhere an `int` is in
play. An `int` is 32 bits, and the 32-bit instruction is often a byte shorter, because it
needs no `REX.W` prefix. The numbered registers use the same scheme, `r9`, then `r9d` for
32 bits, `r9w` for 16 bits and `r9b` for 8 bits.

## A function, and its assembly

Here is a function that scales a value. Put it in `scale.c`:

```c
int scale(int x) {
    return x * 8 + 1;
}
```

Ask cy-asm what the compiler makes of it:

```console
$ cy-asm scale.c
scale:                                  # @scale
# %bb.0:
                                        # kill: def $edi killed $edi def $rdi
	lea	eax, [8*rdi + 1]
	ret
```

Two instructions. The argument `x` arrived in the register `rdi`, for reasons the next
lesson makes precise, and the result leaves in `eax`. The lines starting with `#` are
comments the compiler emitted. `# %bb.0:` labels a basic block, and the `kill` note is
housekeeping about register widths. The work is one instruction:

- `lea eax, [8*rdi + 1]` computes `8*x + 1` and puts it in `eax`. **lea** ("load
  effective address") does the address arithmetic the CPU already has wired up (a base,
  an index, a scale of 1, 2, 4 or 8, and a constant) but keeps the number instead of
  reading memory. The compiler noticed that `x * 8 + 1` fits that shape exactly, so
  there is no multiply instruction at all. Multiplying by a power of two is free here.
- `ret` returns to the caller, taking the return value from `eax`.

## The instructions you will see most

You can read the majority of compiler output with a dozen mnemonics:

```text
mov  dst, src     copy src into dst
lea  dst, [expr]  compute an address expression into dst (no memory touched)
add  dst, src     dst += src
sub  dst, src     dst -= src
imul dst, src     dst *= src (signed)
cmp  a, b         compute a - b, set flags, discard the result
test a, b         compute a & b, set flags, discard the result
jmp / je / jne / jl / jge   jump, always or on a flag from the last cmp/test
call f  /  ret    enter a function / leave it
push / pop        grow / shrink the stack by one 8-byte slot
```

`cmp` and `test` do not store anything. They set *flags*, a tiny register of condition
bits that the next conditional jump or `cmov` reads. That split, compare then branch,
is the whole of how `if` and loops compile, which is the next lesson but one.

## From object file to bytes

`cy-asm` shows the assembly the compiler emits. To see the actual machine code in a
compiled object, compile to an `.o` and disassemble it with `objdump`, the tool that
turns bytes back into instructions, asking for Intel syntax with `-M intel`. Use the
tools named `x86_64-linux-gnu-gcc` and `x86_64-linux-gnu-objdump`. The prefix names
the x86-64 Linux toolchain. On an x86-64 host they are the ordinary `gcc` and
`objdump` under their full names, and on an Arm host they are the cross tools the
course installs, so the bytes below are the same on every machine. A plain `gcc` on
an Arm host would compile for Arm:

```console
$ x86_64-linux-gnu-gcc -std=c23 -c scale.c -o scale.o
$ x86_64-linux-gnu-objdump -d -M intel scale.o

scale.o:     file format elf64-x86-64


Disassembly of section .text:

0000000000000000 <scale>:
   0:	f3 0f 1e fa          	endbr64
   4:	55                   	push   rbp
   5:	48 89 e5             	mov    rbp,rsp
   8:	89 7d fc             	mov    DWORD PTR [rbp-0x4],edi
   b:	8b 45 fc             	mov    eax,DWORD PTR [rbp-0x4]
   e:	c1 e0 03             	shl    eax,0x3
  11:	83 c0 01             	add    eax,0x1
  14:	5d                   	pop    rbp
  15:	c3                   	ret
```

The left column is the address, the middle column is the bytes the CPU reads, and the
right column is objdump's reading of them. This is `gcc -c` with no optimization, so it
is longer than `cy-asm`'s `-O2` view. It spills `x` to the stack and reads it back, and
it multiplies with `shl eax, 0x3`, a shift left by 3, which is times 8, instead of the
single `lea`. `endbr64` is a landing pad for control-flow protection, which Ubuntu's
GCC turns on by default, and you can ignore it for now. The point is that `c1 e0 03`
is `shl eax, 0x3`. The instruction and its bytes are the same fact written two ways.

```quiz
id: eax-vs-rax
question: An instruction writes a 32-bit result into `eax`. What happens to the top 32 bits of `rax`?
options:
  - text: They are set to zero.
    correct: true
    why: On x86-64, any write to a 32-bit register view zeroes the upper half of the full 64-bit register.
  - text: They are left unchanged.
    why: That is true for 8-bit and 16-bit writes, but not for a 32-bit write, which zeroes the top half.
  - text: They are sign-extended from bit 31.
    why: Sign extension happens only with an explicit instruction like movsxd, and a plain 32-bit write zero-fills.
  - text: The result is undefined.
    why: "It is fully defined, and the upper 32 bits become zero."
explain: Writing a 32-bit view such as `eax` always zeroes the upper 32 bits of the 64-bit register. That is why `int` work uses the `e`-registers freely.
```

```quiz
id: trace-lea
question: "In Intel syntax, `lea eax, [8*rdi + 1]` runs with `rdi` holding 5. What is in `eax` afterward, and was memory read?"
options:
  - text: "41, and no memory was read."
    correct: true
    why: lea computes the address expression 8*5 + 1 = 41 and stores the number, and it never dereferences.
  - text: "41, after reading the value at address 41."
    why: lea computes the address but does not read memory, which is why compilers use it for arithmetic.
  - text: "5, because lea only copies rdi."
    why: lea evaluates the full expression 8*rdi + 1, not just the base.
  - text: "Undefined, because [ ] means a memory access."
    why: Brackets in an lea operand are an address computation, not an access, so the result is well defined.
explain: "`lea` computes the bracketed address expression (`8*5 + 1 = 41`) and stores that number, reading no memory. Compilers lean on it for cheap multiply-and-add."
```

## Read your own

```task
id: read-scale
title: Make the compiler reach for lea
goal: |
  In `~/lab/c-and-assembly/addr`, the file `scale.c` has a stub `scale` that
  returns `0`. Rewrite it so `scale(x)` returns `x * 8 + 1`.

  The behavior check builds the function and tests it. The assembly check runs
  `cy-asm scale.c` and confirms the compiler used an `lea` instruction (it folds
  the multiply-and-add into one), which the stub does not.
hints:
  - "The body is a single `return` of an arithmetic expression."
  - "Run `cy-asm scale.c` yourself and look for the `lea` line."
folder: /home/learner/lab/c-and-assembly/addr
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/addr
  cd /home/learner/lab/c-and-assembly/addr
  [ -f scale.h ] || printf 'int scale(int x);\n' > scale.h
  [ -f main.c ] || printf '#include "scale.h"\nint main(void){return 0;}\n' > main.c
  [ -f scale.c ] || printf '#include "scale.h"\nint scale(int x){ (void)x; return 0; }\n' > scale.c
checks:
  - name: scale returns x*8+1
    run: |
      cy-test /home/learner/lab/c-and-assembly/addr <<'C'
      #include <cy/assert.h>
      #include "scale.h"
      CY_TEST(scaling){ CY_ASSERT_EQ(scale(5), 41); CY_ASSERT_EQ(scale(0), 1); }
      C
    expect: ok
  - name: the compiler used an lea
    run: cy-asm /home/learner/lab/c-and-assembly/addr/scale.c | grep -qE '\blea\b' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/c-and-assembly/addr
  cat > scale.c <<'C'
  #include "scale.h"

  int scale(int x) {
      return x * 8 + 1;
  }
  C
  cy-asm scale.c
```

````mistakes
Two traps when you first read disassembly.

The first is asking `cy-asm` for a file that is not there. The path is relative to
where you stand:

```console
$ cy-asm scale.c
There is no file scale.c
```

`cd` into the project first, or give the full path.

The second is forgetting `-M intel` on objdump. objdump defaults to AT&T syntax, which
reverses the operands and decorates them with `%` and `$`. The same `scale.o` then
reads:

```console
$ x86_64-linux-gnu-objdump -d scale.o

scale.o:     file format elf64-x86-64


Disassembly of section .text:

0000000000000000 <scale>:
   0:	f3 0f 1e fa          	endbr64
   4:	55                   	push   %rbp
   5:	48 89 e5             	mov    %rsp,%rbp
   8:	89 7d fc             	mov    %edi,-0x4(%rbp)
   b:	8b 45 fc             	mov    -0x4(%rbp),%eax
   e:	c1 e0 03             	shl    $0x3,%eax
  11:	83 c0 01             	add    $0x1,%eax
  14:	5d                   	pop    %rbp
  15:	c3                   	ret
```

`mov %rsp,%rbp` copies `rsp` into `rbp`, the opposite order from Intel's `mov rbp,rsp`,
and a memory operand such as `-0x4(%rbp)` is Intel's `DWORD PTR [rbp-0x4]`.
Same bytes, same effect, mirrored notation. This course reads Intel throughout, so pass
`-M intel` and your objdump output lines up with cy-asm.
````
