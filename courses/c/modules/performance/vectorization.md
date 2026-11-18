---
id: vectorization
title: Autovectorization and SIMD
summary: "See the compiler turn a 16-bit dot product into packed instructions on its own, see why it only half-does a float dot product, and write the SIMD by hand with the portable vector extension and with SSE intrinsics."
minutes: 20
objectives:
  - Tell from cy-asm and from instruction counts whether a loop was vectorized
  - Explain why floating-point reductions are not vectorized by default and what the flags that allow it trade away
  - Write a vectorized loop by hand with GCC's vector extension, and know what the intrinsics form looks like
sources:
  - title: "GCC: vector extensions"
    url: https://gcc.gnu.org/onlinedocs/gcc/Vector-Extensions.html
  - title: "GCC: optimize options (-ftree-vectorize, -ffast-math)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Optimize-Options.html
  - title: "Intel Intrinsics Guide"
    url: https://www.intel.com/content/www/us/en/docs/intrinsics-guide/index.html
resources:
  - title: "Clang: auto-vectorization in LLVM"
    url: https://llvm.org/docs/Vectorizers.html
    kind: docs
    note: What the loop and SLP vectorizers look for, and the remarks that say why a loop was skipped.
  - title: "pmaddwd, packed multiply and add"
    url: https://www.felixcloutier.com/x86/pmaddwd
    kind: reference
    note: The instruction a 16-bit dot product compiles to, which multiplies and adds in one step.
---

[[c-and-assembly]] showed you a loop that the optimizer rewrote to add four integers per
instruction. That is **SIMD** (single instruction, multiple data): the processor has wide
registers, 128 bits in the baseline x86-64 set, and instructions that treat them as a
row of lanes. The sandbox graders count instructions, so SIMD is the cleanest win there
is: one instruction doing four or eight lanes of work shows up directly as a smaller
number. This lesson shows when the compiler does it for you, when it will not and why,
and how you do it yourself.

## A loop the compiler vectorizes

A dot product of two arrays of 16-bit integers, accumulated in 32 bits, is the building
block of audio filters and image kernels:

```c
#include <stdint.h>

int32_t dot(const int16_t *a, const int16_t *b, long n) {
    int32_t total = 0;
    for (long i = 0; i < n; i++)
        total += a[i] * b[i];
    return total;
}
```

The project around it calls `dot` 200 times on 4,096-element arrays. First the baseline,
then the same build with `-fno-tree-vectorize` in a `cflags` file, the flag that switches
GCC's loop vectorizer off:

```console
$ cy-count .
916301
$ ./prog
121495000
$ echo "-fno-tree-vectorize" > cflags
$ cy-count .
5949001
```

With vectorization on, GCC at `-O2` runs 916,301 instructions. With it off, 5,949,001,
which is 6.5 times as many. The answer is the same, `121495000`. Ask the compiler what it
did, and read the assembly `cy-asm` gives for the same file:

```console
$ gcc -std=c23 -O2 -fopt-info-vec-optimized -c dot.c -o /dev/null
dot.c:5:24: optimized: loop vectorized using 16 byte vectors
$ cy-asm dot.c | grep -E 'pmaddwd|paddd' | sort -u
	paddd	xmm0, xmm1
	paddd	xmm0, xmm2
	paddd	xmm0, xmm4
	paddd	xmm1, xmm0
	paddd	xmm2, xmm3
	pmaddwd	xmm3, xmm5
	pmaddwd	xmm4, xmm6
```

`-fopt-info-vec-optimized` makes GCC report each loop it vectorized. The assembly shows the
instructions: **pmaddwd** multiplies eight pairs of 16-bit values and adds adjacent products into
four 32-bit lanes, and **paddd** adds lanes into the running totals. The `xmm` registers are
128 bits wide. The sandbox uses Clang for `cy-asm`, which picks the same instructions; the
instruction count above comes from GCC's build, and the two compilers agree on this loop.

You can prove the opposite as well. With Clang's vectorizers off, the same function has no
packed instructions at all:

```console
$ cy-asm dot.c -O2 -fno-vectorize -fno-slp-vectorize | grep -cE 'pmaddwd|paddd|xmm'
0
```

## A loop the compiler only half-vectorizes

Now the same dot product over `float`:

```c
float fdot(const float *a, const float *b, long n) {
    float total = 0;
    for (long i = 0; i < n; i++)
        total += a[i] * b[i];
    return total;
}
```

This time the compiler is stuck, and the two compilers handle it differently. Clang stays
scalar and says why:

```console
$ clang -std=c23 -O2 -Rpass-analysis=loop-vectorize -c fdot.c -o /dev/null
fdot.c:6:15: remark: loop not vectorized: cannot prove it is safe to reorder floating-point operations; allow reordering by specifying '#pragma clang loop vectorize(enable)' before the loop or by providing the compiler option '-ffast-math' [-Rpass-analysis=loop-vectorize]
    6 |         total += a[i] * b[i];
      |               ^
```

GCC does something in between. It multiplies four pairs at once with `mulps` but then adds the
four products into `total` one at a time with `addss`, in the original order:

```console
$ gcc -std=c23 -O2 -S -masm=intel fdot.c -o - | grep -E 'mulps|addss'
	mulps	xmm1, xmm3
	addss	xmm0, xmm1
	addss	xmm0, xmm2
	addss	xmm0, xmm2
	addss	xmm0, xmm1
	mulss	xmm1, DWORD PTR [rdi+rax*4]
	addss	xmm0, xmm1
```

The reason is arithmetic. Integer addition can be done in any grouping and gives the same
answer. Floating-point addition cannot: `(a + b) + c` and `a + (b + c)` can differ in the
last bits, because each addition rounds. A vectorized sum adds the elements in four
interleaved groups and combines them at the end, a different order, so it may print a
different last digit. The compiler is not allowed to change your answer behind your back, so
it keeps the additions in order.

Count what that costs. Use a folder holding this file, called `scalar/`:

```console
$ cy-count scalar
3214289
```

If you allow reordering, the compiler vectorizes the whole thing:

```console
$ echo "-ffast-math" > scalar/cflags
$ cy-count scalar
1577120
$ cy-asm scalar/fdot.c -ffast-math | grep -E 'mulps|addps' | head -4
	mulps	xmm4, xmm2
	addps	xmm0, xmm4
	mulps	xmm2, xmm3
	addps	xmm1, xmm2
```

Down from 3,214,289 to 1,577,120. `-ffast-math` is a bundle: it lets the compiler reorder
floating-point arithmetic and also assume there are no NaNs or infinities and that signed
zero does not matter. That can change results, and it can break code that checks for NaN.
It is a decision about your numbers, not a free speed-up, and it applies to the whole
translation unit. Often the better tool is the one in the next section: do the
reordering yourself, only where you have decided it is fine.

```quiz
id: why-float-not-vectorized
question: "At -O2 Clang leaves a `float` sum loop scalar but vectorizes the same loop over `int16_t`. Why?"
options:
  - text: "Floating-point addition is not associative, so vectorizing would change the order of additions and could change the result."
    correct: true
    why: "Integer sums are exact in any order. Float sums round at each step, so a reordering can change the last bits and the compiler may not do it unasked."
  - text: "The CPU has no packed float instructions."
    why: "It does: mulps and addps are packed float instructions, and the fast-math build uses them."
  - text: "Float arrays are always misaligned."
    why: "Alignment is not the obstacle. The reduction order is."
  - text: "-O2 never vectorizes anything."
    why: "It vectorized the integer loop at the same level. The blocker is specific to the float reduction."
explain: "A vectorized reduction changes the order the elements are added. For integers that is harmless; for floats it can change the answer, so the compiler needs permission such as -ffast-math."
```

```quiz
id: trace-mulps-addss
question: "GCC's -O2 loop for the float dot product contains `mulps xmm1, xmm3` followed by four `addss` instructions on `xmm0`. What does that tell you?"
options:
  - text: "The multiplies are vectorized, four lanes at once, but the sum is still accumulated one scalar at a time in order."
    correct: true
    why: "mulps is packed. addss is scalar single, so each product is added to the total separately and in the original order."
  - text: "The whole loop is vectorized, both multiply and add."
    why: "A fully vectorized add would use addps. The scalar addss shows the add was not vectorized."
  - text: "The loop is entirely scalar."
    why: "mulps is a packed instruction, so the multiplications are vectorized."
  - text: "The compiler used -ffast-math."
    why: "With -ffast-math the adds become addps as well. The scalar adds show reordering was not allowed."
explain: "Packed mulps with scalar addss is the signature of an in-order floating-point reduction: the independent multiplies vectorize, and the dependent adds cannot be reordered."
```

## Writing SIMD yourself

When the compiler will not reorder and you decide it is safe, write the lanes yourself.
The most portable way is GCC and Clang's **vector extension**: a type declared with
`vector_size` is a fixed row of lanes, and ordinary operators work on it lane by lane.

```c
#include <string.h>
#include "fdot.h"

typedef float v4 __attribute__((vector_size(16)));

float fdot(const float *a, const float *b, long n) {
    v4 acc = {0, 0, 0, 0};
    long i = 0;
    for (; i + 4 <= n; i += 4) {
        v4 x, y;
        memcpy(&x, a + i, sizeof x);
        memcpy(&y, b + i, sizeof y);
        acc += x * y;
    }
    float total = acc[0] + acc[1] + acc[2] + acc[3];
    for (; i < n; i++)
        total += a[i] * b[i];
    return total;
}
```

`v4` is four floats in 16 bytes. `acc += x * y` multiplies four pairs and adds them into four
separate running totals. The `memcpy` loads four floats from wherever `a + i` points,
without assuming it is 16-byte aligned: a plain cast of `a + i` to `v4 *` would promise an
alignment the array may not have, and breaks the aliasing rules the
[[undefined-behavior-and-the-optimizer]] module covered. At `-O2` the `memcpy` compiles to a single
unaligned load. After the loop, the four partial sums are combined, and a short scalar loop
handles the leftover `n % 4` elements, the same tail the compiler writes for itself.

The loop adds in four interleaved groups, so on non-integer data the last bits may differ from the
scalar loop's. That is the decision `-ffast-math` makes silently and you make here on
purpose. In a folder called `simd/`:

```console
$ cy-count simd
1576689
$ ./simd/prog
10240000
$ cy-asm simd/fdot.c | grep -cE 'mulps|addps'
10
```

1,576,689 instructions against 3,214,289, about half, with the same printed total, and
packed instructions in the assembly.

The same loop written with x86 **intrinsics**, which are C functions that map one to one onto
instructions and are declared in `<immintrin.h>`, looks like this:

```c
#include <immintrin.h>
#include "fdot.h"

float fdot(const float *a, const float *b, long n) {
    __m128 acc = _mm_setzero_ps();
    long i = 0;
    for (; i + 4 <= n; i += 4)
        acc = _mm_add_ps(acc, _mm_mul_ps(_mm_loadu_ps(a + i), _mm_loadu_ps(b + i)));
    float lane[4];
    _mm_storeu_ps(lane, acc);
    float total = lane[0] + lane[1] + lane[2] + lane[3];
    for (; i < n; i++)
        total += a[i] * b[i];
    return total;
}
```

`__m128` is the 128-bit register type, `_mm_loadu_ps` is an unaligned load, and `_mm_mul_ps` and
`_mm_add_ps` are `mulps` and `addps`. It compiles to the same instructions and the same
count, 1,576,489 in an `intrin/` folder. The difference is portability: the vector extension
builds on x86-64 and arm64 and picks the right instructions, while `<immintrin.h>` exists only
on x86, so an arm64 build needs a separate version (NEON, in `<arm_neon.h>`). Reach for the
vector extension first, and for intrinsics when you need a specific instruction the extension
cannot express, behind a `#if` for the target.

Wider registers exist too. AVX2 has 256-bit `ymm` registers, eight floats at a time. The
compiler will use them if you allow it, with the same reduction caveat:

```console
$ cy-asm scalar/fdot.c -ffast-math -mavx2 | grep -E 'ymm' | head -2
	vmovups	ymm4, ymmword ptr [rsi + 4*r8]
	vmovups	ymm5, ymmword ptr [rsi + 4*r8 + 32]
```

But a program built with `-mavx2` crashes with an illegal-instruction error on a CPU without
AVX2, so shipping code compiles the wide path separately and picks it at run time after
asking the CPU what it supports. The baseline flags, which every x86-64 chip runs, give you the
128-bit forms used throughout this lesson.

## Task: vectorize the float dot product by hand

The project holds the `fdot` interface from this lesson. `fdot.c` is a stub, and `ref/`
has the scalar loop to measure against.

```task
id: simd-dot
title: Write the float dot product with vector lanes
goal: |
  In `~/lab/performance/dotprod`, `fdot.c` stubs `fdot(a, b, n)` to return `0`. Write it
  so it returns the dot product of the first `n` floats of `a` and `b`, using the
  **vector extension**: a `float` vector type of four lanes, `memcpy` loads, a four-lane
  accumulator, a horizontal sum, and a scalar tail for the last `n % 4` elements.

  Checks: the answers are right (including lengths that are not a multiple of four), the
  assembly from `cy-asm fdot.c` contains packed `mulps` and `addps`, and `cy-count`
  comes in under 60 percent of the scalar baseline in `ref/`.
hints:
  - "`typedef float v4 __attribute__((vector_size(16)));` then `acc += x * y;` works lane by lane."
  - "Load with `memcpy(&x, a + i, sizeof x)`: it does not assume alignment."
  - "After the loop, `acc[0] + acc[1] + acc[2] + acc[3]` is the horizontal sum; then loop over the leftover elements."
folder: /home/learner/lab/performance/dotprod
setup: |
  d=/home/learner/lab/performance/dotprod
  mkdir -p $d/ref
  [ -f $d/fdot.h ] || cat > $d/fdot.h <<'C'
  #ifndef FDOT_H
  #define FDOT_H

  /* The dot product of the first n floats of a and b. */
  float fdot(const float *a, const float *b, long n);

  #endif
  C
  [ -f $d/fdot.c ] || cat > $d/fdot.c <<'C'
  #include "fdot.h"

  float fdot(const float *a, const float *b, long n) {
      (void)a;
      (void)b;
      (void)n;
      return 0;
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "fdot.h"

  int main(void) {
      static float a[4096], b[4096];
      for (int i = 0; i < 4096; i++) {
          a[i] = (float)(i % 16);
          b[i] = (float)(i % 4);
      }
      float t = 0;
      for (int pass = 0; pass < 200; pass++)
          t += fdot(a, b, 4096);
      printf("%.0f\n", t);
      return 0;
  }
  C
  [ -f $d/ref/fdot.h ] || cp $d/fdot.h $d/ref/fdot.h
  [ -f $d/ref/main.c ] || cp $d/main.c $d/ref/main.c
  [ -f $d/ref/fdot.c ] || cat > $d/ref/fdot.c <<'C'
  #include "fdot.h"

  float fdot(const float *a, const float *b, long n) {
      float total = 0;
      for (long i = 0; i < n; i++)
          total += a[i] * b[i];
      return total;
  }
  C
checks:
  - name: the dot products are right
    run: |
      cy-test /home/learner/lab/performance/dotprod <<'C'
      #include <cy/assert.h>
      #include "fdot.h"
      CY_TEST(eight) {
          float a[8] = {1, 2, 3, 4, 5, 6, 7, 8};
          float b[8] = {2, 2, 2, 2, 2, 2, 2, 2};
          CY_ASSERT(fdot(a, b, 8) == 72.0f);
      }
      CY_TEST(tail) {
          float a[7] = {1, 2, 3, 4, 5, 6, 7};
          float b[7] = {1, 1, 1, 1, 1, 1, 1};
          CY_ASSERT(fdot(a, b, 7) == 28.0f);
          CY_ASSERT(fdot(a, b, 3) == 6.0f);
      }
      CY_TEST(empty) {
          float a[1] = {5};
          CY_ASSERT(fdot(a, a, 0) == 0.0f);
      }
      C
    expect: ok
  - name: the assembly has packed multiplies and adds
    run: |
      n=$(cy-asm /home/learner/lab/performance/dotprod/fdot.c | grep -cE 'mulps|addps')
      [ "$n" -ge 2 ] && echo yes || echo no
    expect: "yes"
  - name: same total, far fewer instructions
    run: |
      d=/home/learner/lab/performance/dotprod
      out=$(cy-run $d)
      [ "$out" = "10240000" ] || { echo "wrong total: $out"; exit 0; }
      a=$(cy-count $d)
      b=$(cy-count $d/ref)
      [ $((a * 10)) -lt $((b * 6)) ] && echo ok || echo "instructions: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/dotprod
  cat > fdot.c <<'C'
  #include <string.h>
  #include "fdot.h"

  typedef float v4 __attribute__((vector_size(16)));

  float fdot(const float *a, const float *b, long n) {
      v4 acc = {0, 0, 0, 0};
      long i = 0;
      for (; i + 4 <= n; i += 4) {
          v4 x, y;
          memcpy(&x, a + i, sizeof x);
          memcpy(&y, b + i, sizeof y);
          acc += x * y;
      }
      float total = acc[0] + acc[1] + acc[2] + acc[3];
      for (; i < n; i++)
          total += a[i] * b[i];
      return total;
  }
  C
  cy-count .
```

````mistakes
Treating `-ffast-math` as a safe speed-up. It lets the compiler assume NaN never happens,
so a check for NaN can be deleted. This function is meant to reject a bad reading:

```c
int valid(float x) { return !(x != x); }
```

At `-O2`, `x != x` is the NaN test and the compiled code performs it:

```console
$ cy-asm valid.c
valid:                                  # @valid
	xor	eax, eax
	ucomiss	xmm0, xmm0
	setnp	al
	ret
```

Add `-ffast-math` and the whole function becomes a constant:

```console
$ cy-asm valid.c -ffast-math
valid:                                  # @valid
	mov	eax, 1
	ret
```

Every reading, NaN included, now passes. Use the flag only on code whose results you
have checked, in the files that need it, not across a whole build.

Reading an unaligned vector with a pointer cast. `*(v4 *)(a + i)` promises 16-byte
alignment, and on a pointer that does not have it the load faults or the optimizer
acts on the promise. The `memcpy` form in the lesson makes no such promise and costs the
same at `-O2`.

Using a wide intrinsic without enabling its instruction set. The 256-bit AVX types need
`-mavx` (or `-mavx2`). Without it the compiler refuses, and each compiler words it its own way:

```console
$ gcc -std=c23 -O2 -c wide.c -o wide.o
/usr/lib/gcc/x86_64-linux-gnu/15/include/avxintrin.h:131:1: error: inlining failed in call to 'always_inline' '_mm256_add_ps': target specific option mismatch
$ clang -std=c23 -O2 -c wide.c -o wide.o
wide.c:3:42: error: always_inline function '_mm256_add_ps' requires target feature 'avx', but would be inlined into function 'add8' that is compiled without support for 'avx'
```

Clang names the missing feature, `avx`, directly. Then remember the cost: the binary now
needs a CPU that has it. The baseline 128-bit SSE intrinsics need no flag on x86-64.

Checking a vectorized result against the scalar one with `==`. Different summation orders
can give different last bits. In your own tests compare with a tolerance, unless, like this
task's exact small integers, every sum is exactly representable.
````
