---
id: optimization-levels
title: -O0 against -O2
summary: "Put the same loop through -O0 and -O2 and watch the optimizer keep values in registers, drop the stack traffic, and vectorize the body to add several elements at once."
minutes: 17
objectives:
  - Contrast the stack-bound -O0 output with register-kept -O2 output
  - Recognize vectorized code by its xmm registers and packed instructions
  - Explain why some loops vectorize and some do not
sources:
  - title: "GCC: optimize options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "Clang command line reference"
    url: https://clang.llvm.org/docs/ClangCommandLineReference.html
  - title: "Modern C, 3rd edition: performance and the optimizer"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "paddd and the SSE2 integer instructions"
    url: https://www.felixcloutier.com/x86/paddb:paddw:paddd:paddq
    kind: reference
    note: What a packed add does to four 32-bit lanes at once.
---

The assembly you have read so far was mostly at `-O2`, where the compiler works hard,
with a few `-O0` detours to see the literal shape of the source. This lesson puts the
two side by side on one function, because the gap between them is where most of a
compiler's value lives, and because reading optimized output is a different skill: the
instructions no longer line up with the statements. **cy-asm defaults to `-O2`**, so
`cy-asm file.c` already shows you the optimized view; pass `-O0` to see the naive one.

## The same loop, twice

Here is a sum over an array:

```c
int sum_array(const int *a, long n) {
    int total = 0;
    for (long i = 0; i < n; i++)
        total += a[i];
    return total;
}
```

Unoptimized, every variable lives on the stack and is loaded and stored each pass:

```console
$ cy-asm dot.c -O0
sum_array:                              # @sum_array
	...
.LBB0_1:                                # =>This Inner Loop Header: Depth=1
	mov	rax, qword ptr [rbp - 32]
	cmp	rax, qword ptr [rbp - 16]
	jge	.LBB0_4
# %bb.2:
	mov	rax, qword ptr [rbp - 8]
	mov	rcx, qword ptr [rbp - 32]
	mov	eax, dword ptr [rax + 4*rcx]
	add	eax, dword ptr [rbp - 20]
	mov	dword ptr [rbp - 20], eax
# %bb.3:
	mov	rax, qword ptr [rbp - 32]
	add	rax, 1
	mov	qword ptr [rbp - 32], rax
	jmp	.LBB0_1
.LBB0_4:
	...
```

Count the memory traffic: `i` is reloaded from `[rbp - 32]` three times a pass, `total`
from `[rbp - 20]` twice, and both are stored back every iteration. This is a faithful,
slow translation of the source. The `-O0` compiler keeps nothing in registers between
statements so that a debugger can show you every variable at every line.

Now the same function at `-O2`:

```console
$ cy-asm dot.c
sum_array:                              # @sum_array
	...
.LBB0_6:                                # =>This Inner Loop Header: Depth=1
	movdqu	xmm2, xmmword ptr [rdi + 4*rax]
	paddd	xmm0, xmm2
	movdqu	xmm2, xmmword ptr [rdi + 4*rax + 16]
	paddd	xmm1, xmm2
	add	rax, 8
	cmp	rcx, rax
	jne	.LBB0_6
	...
```

The stack traffic is gone, and the loop now adds eight elements per pass. An **xmm
register** (`xmm0`, `xmm1`, `xmm2`) is 128 bits wide, four 32-bit integers side by side.
`movdqu xmm2, xmmword ptr [rdi + 4*rax]` loads four `int`s at once, and **paddd**
("packed add doubleword") adds four lanes in one instruction. Two of those, on `xmm0`
and `xmm1`, handle eight elements before the `add rax, 8` and the backward jump. This is
**vectorization**: the optimizer rewrote the scalar loop to use **SIMD** (single
instruction, multiple data) so one instruction does four or eight adds. A tail (not
shown) mops up the elements left when `n` is not a multiple of eight.

The behavior is identical: both versions return the same sum. Only the speed and the
shape differ. Reading the `-O2` version, you no longer map one instruction to one line;
you recognize patterns, and `paddd` on an `xmm` register is the pattern for "this loop
was vectorized."

## Not every loop vectorizes

The integer sum vectorized because addition of `int`s can be reordered freely: grouping
the additions differently gives the same total. Floating-point addition is different. It
is not associative, so adding the lanes in a different order can change the last bit, and
the compiler will not do that behind your back. The same loop over `float` stays scalar:

```console
$ cy-asm fsum.c | grep addss
	addss	xmm0, dword ptr [rdi + 4*rax]
```

**addss** ("add scalar single") adds one `float` at a time; there is no `addps` (the
packed, four-lane version), so the loop did not vectorize. Tell the compiler you accept
reordered floating-point and it will:

```console
$ cy-asm fsum.c -O2 -ffast-math | grep -c addps
2
```

With `-ffast-math`, the packed `addps` appears and the loop vectorizes. That flag trades
strict IEEE results for speed, so it is a choice, not a default. The lesson for reading
assembly: when a loop you expected to vectorize did not, the reason is usually that the
optimizer was not allowed to, not that it failed to notice.

```quiz
id: why-o0-stack
question: Why does the -O0 version of the loop load and store i and total on every iteration?
options:
  - text: At -O0 the compiler keeps variables in memory between statements so a debugger can read each one.
    correct: true
    why: -O0 prioritizes debuggability and a literal translation over speed, so values stay on the stack.
  - text: The x86-64 architecture cannot keep a loop counter in a register.
    why: It can, and -O2 does exactly that; -O0 simply chooses not to.
  - text: The array is volatile, forcing every access to memory.
    why: Nothing here is volatile; the memory traffic is a property of -O0, not of the types.
  - text: Because the loop uses a long index.
    why: The index type does not force spilling; -O2 keeps a long counter in a register.
explain: -O0 keeps every variable in memory between statements for a faithful, debuggable translation, which is why counters are reloaded and stored each pass. -O2 keeps them in registers.
```

```quiz
id: trace-vectorized
question: "You see `paddd xmm0, xmm2` inside a loop body, where `xmm2` was just loaded with `movdqu` from the array. How many array elements does this one instruction add?"
options:
  - text: "Four 32-bit elements, one per lane of the 128-bit register."
    correct: true
    why: An xmm register holds four 32-bit ints, and paddd adds all four lanes at once.
  - text: "One element, like a scalar add."
    why: paddd is the packed form; the scalar form is add or addss. Packed means all lanes at once.
  - text: "Eight elements."
    why: One xmm holds four 32-bit ints; eight per pass needs two paddd instructions on two registers.
  - text: "As many as fit in the array."
    why: One paddd handles exactly one register's worth, four 32-bit lanes.
explain: "A 128-bit `xmm` holds four 32-bit integers, and `paddd` adds all four lanes in one instruction. The loop here uses two such registers, so it adds eight elements per pass."
```

## See the two levels yourself

```task
id: vectorize-loop
title: Get a loop to vectorize
goal: |
  In `~/lab/c-and-assembly/vec`, `sum.c` stubs `sum_array` to return `0`.
  Write the loop that returns the sum of the first `n` elements of `a`.

  cy-asm builds at `-O2` by default, so once the loop is real the optimizer
  vectorizes it. The assembly check looks for a packed add or an `xmm` register,
  neither of which the stub produces. Then try `cy-asm sum.c -O0` to see the slow
  version.
hints:
  - "A `for` loop over `0..n` accumulating `a[i]` into a running total."
  - "Check with `cy-asm sum.c` and look for `paddd` or an `xmm` register; `cy-asm sum.c -O0` shows the scalar form."
folder: /home/learner/lab/c-and-assembly/vec
setup: |
  mkdir -p /home/learner/lab/c-and-assembly/vec
  cd /home/learner/lab/c-and-assembly/vec
  [ -f sum.h ] || printf 'int sum_array(const int *a, long n);\n' > sum.h
  [ -f main.c ] || printf '#include "sum.h"\nint main(void){return 0;}\n' > main.c
  [ -f sum.c ] || printf '#include "sum.h"\nint sum_array(const int *a, long n){ (void)a; (void)n; return 0; }\n' > sum.c
checks:
  - name: the sum is right
    run: |
      cy-test /home/learner/lab/c-and-assembly/vec <<'C'
      #include <cy/assert.h>
      #include "sum.h"
      CY_TEST(adds){ int v[5]={1,2,3,4,5}; CY_ASSERT_EQ(sum_array(v,5), 15); int w[8]={10,10,10,10,10,10,10,10}; CY_ASSERT_EQ(sum_array(w,8), 80); }
      C
    expect: ok
  - name: the loop vectorized at -O2
    run: cy-asm /home/learner/lab/c-and-assembly/vec/sum.c | grep -qE 'paddd|xmm' && echo yes || echo no
    expect: yes
solution: |
  cd /home/learner/lab/c-and-assembly/vec
  cat > sum.c <<'C'
  #include "sum.h"

  int sum_array(const int *a, long n) {
      int total = 0;
      for (long i = 0; i < n; i++)
          total += a[i];
      return total;
  }
  C
  cy-asm sum.c
```

````mistakes
The most common surprise here is a loop that refuses to vectorize. A `float` reduction
is the classic case: at `-O2` it stays scalar, one `addss` per element, because the
compiler may not reorder floating-point additions without changing the result:

```console
$ cy-asm fsum.c | grep -c addps
0
```

Zero packed adds. The fix is a flag, not a code change: `-ffast-math` lets the compiler
reorder, and `addps` appears. Reach for it knowingly, because it also relaxes NaN and
infinity handling. The reading lesson stands on its own: an absent `addps` is usually a
rule the optimizer was obeying, so ask what you forbade before assuming the compiler
missed it.
````
