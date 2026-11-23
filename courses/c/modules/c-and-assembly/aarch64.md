---
id: aarch64
title: AArch64 for comparison
summary: "Read the same functions on AArch64, the 64-bit ARM instruction set, and name what differs: the register names, the load/store split, and a different argument convention."
minutes: 15
objectives:
  - Map x86-64 registers and argument passing to their AArch64 equivalents
  - Explain the load/store split and the w/x register views
  - Read a simple function on both instruction sets and name the differences
sources:
  - title: "Clang command line reference: target selection"
    url: https://clang.llvm.org/docs/CrossCompilation.html
  - title: "GCC: AArch64 options"
    url: https://gcc.gnu.org/onlinedocs/gcc/AArch64-Options.html
  - title: "Modern C, 3rd edition: portability and the machine"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "Arm 64-bit architecture (AAPCS64) ABI"
    url: https://github.com/ARM-software/abi-aa
    kind: spec
    note: "The official calling convention for AArch64: argument registers, return register, the stack."
---

Everything so far has been x86-64, because the course pins one instruction set so the
captured output is the same on every machine. But the phone in your pocket, most Macs,
and a growing share of servers run *AArch64*, the 64-bit Arm instruction set, also
written arm64. Reading one other architecture is enough to separate what is C from what
is x86, and to recognize the shape of your code on an Arm machine. If your sandbox runs on
an Apple Silicon Mac, it is AArch64 underneath. Either way you can ask Clang for AArch64
by name with a target flag, and the output is as deterministic as `cy-asm`'s. For the
`scale.c` from the first lesson:

```console
$ clang --target=aarch64-linux-gnu -S -O2 scale.c -o -
	.file	"scale.c"
	.text
	.globl	scale                           // -- Begin function scale
	.p2align	2
	.type	scale,@function
scale:                                  // @scale
	.cfi_startproc
// %bb.0:
	mov	w8, #1                          // =0x1
	orr	w0, w8, w0, lsl #3
	ret
.Lfunc_end0:
	.size	scale, .Lfunc_end0-scale
	.cfi_endproc
                                        // -- End function
	.ident	"Ubuntu clang version 21.1.8 (6ubuntu1)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
```

That cross-compiles `scale.c` to AArch64 assembly without running anything. Comments
start with `//` here, and the lines that start with a dot are directives to the
assembler, which `cy-asm` drops from its x86-64 output. Only three lines are
instructions. From here on, the commands pipe the output through
`grep -v '^\s*[.]\|^\s*//'`, which drops every line that starts with a dot and every line
that is only a comment, so what remains reads like `cy-asm`'s.

## The same function, two instruction sets

Recall `scale(x)` returning `x * 8 + 1`. On x86-64:

```console
$ cy-asm scale.c
scale:                                  # @scale
# %bb.0:
                                        # kill: def $edi killed $edi def $rdi
	lea	eax, [8*rdi + 1]
	ret
```

On AArch64:

```console
$ clang --target=aarch64-linux-gnu -S -O2 scale.c -o - | grep -v '^\s*[.]\|^\s*//'
scale:                                  // @scale
	mov	w8, #1                          // =0x1
	orr	w0, w8, w0, lsl #3
	ret
```

Three differences jump out. First, the registers have different names. The argument is
in `w0`, not `edi`, and the result leaves in `w0`, not `eax`. Second, there is no `lea`,
because AArch64 folds the shift into the arithmetic instruction itself.
`orr w0, w8, w0, lsl #3` means "`w0 = w8 OR (w0 << 3)`", and since `w8` holds `1` and
`w0 << 3` is `x * 8`, whose low three bits are zero, the OR acts as an add, giving
`x * 8 + 1`. The `lsl`, "logical shift left", is a modifier on the operand, something x86
arithmetic instructions cannot do. Third, the instruction count is similar but the
style is regular. Every AArch64 instruction is exactly 4 bytes, where x86 instructions
vary from 1 to 15.

## w and x: one register, two widths

AArch64 has 31 general-purpose registers, `x0` through `x30`. Each has a 32-bit view
named with `w` instead of `x`, so `w0` is the low 32 bits of `x0`. This is the same idea
as `eax` being the low half of `rax`, and writing `w0` zeroes the top half of `x0` just as
writing `eax` zeroes the top of `rax`. An `int` uses the `w` view, and a `long` or a
pointer uses the `x` view.

The argument convention is simpler to state than System V. The first eight integer or
pointer arguments go in `x0` through `x7`, or `w0` through `w7`, and the return value
comes back in `x0`. For the six-argument `pick` in `args.c`, returning `a + f`:

```console
$ clang --target=aarch64-linux-gnu -S -O2 args.c -o - | grep -v '^\s*[.]\|^\s*//'
pick:                                   // @pick
	add	w0, w5, w0
	ret
```

`a` is `w0`, the first argument, and `f` is `w5`, the sixth, so `a + f` is
`add w0, w5, w0`, with the result in `w0`. Compare the x86-64 version from the
calling-convention lesson, `lea eax, [rdi + r9]`. The sixth argument was `r9` there and is
`w5` here, and eight registers are available for arguments instead of six.

## Load and store, kept separate

The deepest difference is that AArch64 is a *load/store architecture*. Arithmetic
instructions work only on registers, and memory is touched only by dedicated `ldr`, load,
and `str`, store, instructions. On x86 an instruction like `add` can read a memory operand
directly, and AArch64 never does that. Watch the struct accessors from `packet.c`:

```console
$ clang --target=aarch64-linux-gnu -S -O2 packet.c -o - | grep -v '^\s*[.]\|^\s*//'
dst_of:                                 // @dst_of
	ldr	w0, [x0, #4]
	ret
ttl_of:                                 // @ttl_of
	ldrb	w0, [x0, #10]
	ret
```

The addressing is the same arithmetic you read on x86. `dst` is `[x0, #4]`, base plus
offset 4, and `ttl` is `[x0, #10]`. But the instruction is explicit about being a load,
`ldr`, "load register", for the 4-byte `dst`, and `ldrb`, "load register byte", for the
one-byte `ttl`. On x86 these were `mov` and `movzx` with a memory operand. Same layout,
same offsets, because the struct's bytes do not change with the instruction set, and
different verbs for touching memory.

```quiz
id: arg-register-aarch64
question: On AArch64, where does the first integer argument arrive, and where does the return value go?
options:
  - text: The argument in x0, or w0, and the return value in x0.
    correct: true
    why: AAPCS64 passes the first eight integer arguments in x0-x7 and returns in x0.
  - text: The argument in rdi, the return value in rax.
    why: Those are the x86-64 System V registers. AArch64 uses x0-x7 and returns in x0.
  - text: The argument in x8, the return value in x8.
    why: x8 has a special role, the indirect result location for a large returned struct.
  - text: Both on the stack.
    why: The first eight integer arguments are in registers, not on the stack.
explain: AArch64's convention passes the first eight integer or pointer arguments in x0 through x7 and returns the result in x0, so both the first argument and the return value use x0.
```

```quiz
id: trace-ldstr
question: "On AArch64 you see `ldrb w0, [x0, #10]` then `ret`, where x0 held a struct pointer. What is the x86-64 equivalent of that load, and what does it do?"
options:
  - text: "`movzx eax, byte ptr [rdi + 10]`: load one byte at offset 10, zero-extended, and return it."
    correct: true
    why: ldrb loads a byte and zero-extends it into w0, and the x86 form is movzx from byte ptr at the same offset.
  - text: "`mov eax, dword ptr [rdi + 10]`: load four bytes at offset 10."
    why: ldrb loads one byte, not four. The four-byte load is ldr, matching a dword mov.
  - text: "`lea rax, [rdi + 10]`: compute the address without reading it."
    why: ldrb reads memory, and lea would not. This is a load, so it dereferences.
  - text: "`add rax, 10`: add 10 to the pointer."
    why: ldrb reads the byte at base+10, and does more than add the offset.
explain: "`ldrb` loads a single byte at `[x0, #10]` and zero-extends it into `w0`. On x86-64 that is `movzx eax, byte ptr [rdi + 10]`, with the same offset and the same zero-extended byte load."
```

## Read the same function on both

```task
id: both-isas
title: One function, two instruction sets
goal: |
  In `~/lab/c-and-assembly/arm`, `scale.c` stubs `scale` to return `0`. Make it
  return `x * 8 + 1`, the same function from the first lesson.

  One check reads the x86-64 output with `cy-asm` and confirms the `lea`. The
  other cross-compiles to AArch64 with Clang and confirms the shift, `lsl`, that
  folds into the `orr`. The stub, a constant, produces neither.
hints:
  - "The body is `return x * 8 + 1;`, exactly as in the registers lesson."
  - "For x86-64 run `cy-asm scale.c`, and for AArch64 run `clang --target=aarch64-linux-gnu -S -O2 scale.c -o -`."
folder: /home/learner/lab/c-and-assembly/arm
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/arm
  cd /home/learner/lab/c-and-assembly/arm
  [ -f scale.h ] || printf 'int scale(int x);\n' > scale.h
  [ -f main.c ] || printf '#include "scale.h"\nint main(void){return 0;}\n' > main.c
  [ -f scale.c ] || printf '#include "scale.h"\nint scale(int x){ (void)x; return 0; }\n' > scale.c
checks:
  - name: scale returns x*8+1
    run: |
      cy-test /home/learner/lab/c-and-assembly/arm <<'C'
      #include <cy/assert.h>
      #include "scale.h"
      CY_TEST(scaling){ CY_ASSERT_EQ(scale(5), 41); CY_ASSERT_EQ(scale(0), 1); }
      C
    expect: ok
  - name: x86-64 uses an lea
    run: cy-asm /home/learner/lab/c-and-assembly/arm/scale.c | grep -qE '\blea\b' && echo yes || echo no
    expect: yes
  - name: AArch64 folds a shift into the arithmetic
    run: clang --target=aarch64-linux-gnu -S -O2 /home/learner/lab/c-and-assembly/arm/scale.c -o - 2>/dev/null | grep -qE 'lsl|orr' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/c-and-assembly/arm
  cat > scale.c <<'C'
  #include "scale.h"

  int scale(int x) {
      return x * 8 + 1;
  }
  C
  cy-asm scale.c
  clang --target=aarch64-linux-gnu -S -O2 scale.c -o -
```

````mistakes
The mistake is assuming every tool follows one instruction set. `cy-asm` always emits
x86-64, on purpose, so every learner reads the same assembly. The tools that build and
run your code, `gcc` and the `cy-build`, `cy-test` and `cy-run` graders, compile for the
machine the sandbox runs on. On an Arm host, such as an Apple Silicon Mac, that is
AArch64:

```console
$ gcc -std=c23 -c scale.c -o scale.o
$ file scale.o
scale.o: ELF 64-bit LSB relocatable, ARM aarch64, version 1 (SYSV), not stripped
```

This capture comes from an Arm host. On an x86-64 host the same two commands report an
`x86-64` object. Either way the behaviour checks pass, because the C means the same on
both, while the assembly checks read `cy-asm`'s x86-64 or the AArch64 you ask Clang for
by name. An object built for one instruction set does not run on the other, because the
CPU does not understand its instructions. When a lesson needs x86-64 code to run, it
builds with `x86_64-linux-gnu-gcc` and runs the result with `cy-x86`, as the inline
assembly lesson does.
````
