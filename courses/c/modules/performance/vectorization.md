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
instruction. That is *SIMD*, single instruction, multiple data. The processor has wide
registers, 128 bits in the baseline x86-64 set and in Arm's NEON, and instructions that
treat them as a row of lanes. The sandbox graders count instructions, so SIMD is the
cleanest win there is. One instruction doing four or eight lanes of work shows up
directly as a smaller number. This lesson shows when the compiler does it for you, when it will not and why,
and how you do it yourself.

## A loop the compiler vectorizes

A dot product of two arrays of 16-bit integers, accumulated in 32 bits, is the building
block of audio filters and image kernels. The module exam starts from this project.
`dot.h` declares the function:

```c
#ifndef DOT_H
#define DOT_H

#include <stdint.h>

int32_t dot(const int16_t *a, const int16_t *b, long n);

#endif
```

`dot.c` defines it:

```c
#include "dot.h"

int32_t dot(const int16_t *a, const int16_t *b, long n) {
    int32_t total = 0;
    for (long i = 0; i < n; i++)
        total += a[i] * b[i];
    return total;
}
```

And `main.c` calls it 200 times on 4,096-element arrays:

```c
#include <stdio.h>
#include "dot.h"

int main(void) {
    static int16_t a[4096], b[4096];
    for (int i = 0; i < 4096; i++) {
        a[i] = (int16_t)(i % 100);
        b[i] = (int16_t)(i % 7);
    }
    int32_t t = 0;
    for (int pass = 0; pass < 200; pass++)
        t += dot(a, b, 4096);
    printf("%d\n", t);
    return 0;
}
```

First the baseline, then the same build with `-fno-tree-vectorize` in a `cflags` file, the
flag that switches GCC's loop vectorizer off. These counts come from an Arm host:

```console
$ cy-count .
845219
$ ./prog
121495000
$ echo "-fno-tree-vectorize" > cflags
$ cy-count .
5076521
$ rm cflags
```

With vectorization on, GCC at `-O2` runs 845,219 instructions. With it off, 5,076,521,
six times as many. The answer is the same, `121495000`. Ask the compiler what it did:

```console
$ gcc -std=c23 -O2 -fopt-info-vec-optimized -c dot.c -o /dev/null
dot.c:5:24: optimized: loop vectorized using 16 byte vectors
```

`-fopt-info-vec-optimized` makes GCC report each loop it vectorized, here the loop on line
5 of `dot.c`, using 16-byte vectors. The program `cy-count` builds shows how. The last
build had the vectorizer off, so build again first:

```console
$ cy-count .
845219
$ objdump -d --no-show-raw-insn prog | sed -n '/<dot>:/,/ret/p' | grep -E 'ldr.*q|smlal|addv'
 928:	ldr	q29, [x4, x3]
 92c:	ldr	q30, [x1, x3]
 934:	smlal	v31.4s, v29.4h, v30.4h
 938:	smlal2	v31.4s, v29.8h, v30.8h
 944:	addv	s31, v31.4s
```

Each `ldr q` loads 16 bytes, eight `int16_t` values, from one array. `smlal`, signed
multiply-accumulate long, multiplies the low four pairs, widens the products to 32 bits and
adds them into the four lanes of `v31`, and `smlal2` does the same for the high four. After
the loop, `addv` adds the four lanes into one total. That is eight elements per trip instead
of one. `cy-asm` shows the x86-64 version, which Clang builds:

```console
$ cy-asm dot.c | grep -E 'pmaddwd|paddd' | sort -u
	paddd	xmm0, xmm1
	paddd	xmm0, xmm2
	paddd	xmm0, xmm4
	paddd	xmm1, xmm0
	paddd	xmm2, xmm3
	pmaddwd	xmm3, xmm5
	pmaddwd	xmm4, xmm6
```

`pmaddwd` multiplies eight pairs of 16-bit values and adds adjacent products into four
32-bit lanes, and `paddd` adds lanes into the running totals. The `xmm` registers are 128
bits wide. GCC building for x86-64 vectorizes the loop the same way:

```console
$ x86_64-linux-gnu-gcc -std=c23 -O2 -fopt-info-vec-optimized -c dot.c -o /dev/null
dot.c:5:24: optimized: loop vectorized using 16 byte vectors
```

You can prove the opposite as well. With Clang's vectorizers off, the same function has no
packed instructions at all:

```console
$ cy-asm dot.c -O2 -fno-vectorize -fno-slp-vectorize | grep -cE 'pmaddwd|paddd|xmm'
0
```

## A loop the compiler only half-vectorizes

Now the same dot product over `float`. This is the scalar `fdot.c` from this lesson's task,
in a folder called `scalar/` with the task's `fdot.h` and `main.c`:

```c
#include "fdot.h"

float fdot(const float *a, const float *b, long n) {
    float total = 0;
    for (long i = 0; i < n; i++)
        total += a[i] * b[i];
    return total;
}
```

This time the compilers are stuck, and two compilers on two targets handle it four ways.
Clang building for x86-64 stays scalar and says why:

```console
$ clang --target=x86_64-linux-gnu -std=c23 -O2 -Rpass-analysis=loop-vectorize -c scalar/fdot.c -o /dev/null
scalar/fdot.c:6:15: remark: loop not vectorized: cannot prove it is safe to reorder floating-point operations; allow reordering by specifying '#pragma clang loop vectorize(enable)' before the loop or by providing the compiler option '-ffast-math' [-Rpass-analysis=loop-vectorize]
    6 |         total += a[i] * b[i];
      |               ^
```

GCC building for x86-64 does something in between. It multiplies four pairs at once with
`mulps` but then adds the four products into `total` one at a time with `addss`, in the
original order:

```console
$ x86_64-linux-gnu-gcc -std=c23 -O2 -S -masm=intel scalar/fdot.c -o - | grep -E 'mulps|addss|mulss'
	mulps	xmm1, xmm3
	addss	xmm0, xmm1
	addss	xmm0, xmm2
	addss	xmm0, xmm2
	addss	xmm0, xmm1
	mulss	xmm1, DWORD PTR [rdi+rax*4]
	addss	xmm0, xmm1
```

The `mulss` and the last `addss` are the scalar tail for the leftover elements. Clang
building for Arm takes the same half step on its own and reports it as a vectorized loop,
four lanes of packed `fmul` and the adds still one at a time in order. GCC building for
Arm does not vectorize the loop at all:

```console
$ clang -std=c23 -O2 -Rpass=loop-vectorize -c scalar/fdot.c -o /dev/null
scalar/fdot.c:5:5: remark: vectorized loop (vectorization width: 4, interleaved count: 2) [-Rpass=loop-vectorize]
    5 |     for (long i = 0; i < n; i++)
      |     ^
$ gcc -std=c23 -O2 -fopt-info-vec-missed -c scalar/fdot.c -o /dev/null
scalar/fdot.c:5:24: missed: couldn't vectorize loop
scalar/fdot.c:5:24: missed: may need non-SLP handling
```

Those two commands run the host's own compilers, so this pair is from the Arm host.

The reason is arithmetic. Integer addition can be done in any grouping and gives the same
answer. Floating-point addition cannot: `(a + b) + c` and `a + (b + c)` can differ in the
last bits, because each addition rounds. A vectorized sum adds the elements in four
interleaved groups and combines them at the end, a different order, so it may print a
different last digit. The compiler is not allowed to change your answer behind your back, so
it keeps the additions in order.

Count what that costs on the Arm host:

```console
$ cy-count scalar
5853625
$ ./scalar/prog
10240000
```

`-ffast-math` allows reordering. With it, GCC for x86-64 vectorizes the whole loop at `-O2`,
packed adds included, and so does Clang, which `cy-asm` shows:

```console
$ x86_64-linux-gnu-gcc -std=c23 -O2 -ffast-math -fopt-info-vec-optimized -c scalar/fdot.c -o /dev/null
scalar/fdot.c:5:24: optimized: loop vectorized using 16 byte vectors
$ cy-asm scalar/fdot.c -ffast-math | grep -E 'mulps|addps' | head -4
	mulps	xmm4, xmm2
	addps	xmm0, xmm4
	mulps	xmm2, xmm3
	addps	xmm1, xmm2
```

On the Arm host GCC still says no at `-O2`:

```console
$ echo "-ffast-math" > scalar/cflags
$ cy-count scalar
5034445
$ gcc -std=c23 -O2 -ffast-math -fopt-info-vec-missed -c scalar/fdot.c -o /dev/null
scalar/fdot.c:5:24: missed: couldn't vectorize loop
scalar/fdot.c:5:24: missed: Loop costings not worthwhile.
```

The count dropped by about a seventh, and not from SIMD. `-ffast-math` also lets GCC fuse
each multiply and add into one `fmadd` instruction, which it does not do under `-std=c23`.
The vectorizer itself turned the loop down. At `-O2` GCC uses its cheapest cost model,
which vectorizes only a loop it is sure gains with little extra code, and on this target it
judged the vector loop not worth it. `-O3` uses a fuller cost model. `cy-count` puts the
`cflags` after its own `-O2`, and the last `-O` on a GCC command line wins:

```console
$ echo "-O3 -ffast-math" > scalar/cflags
$ cy-count scalar
1350245
$ rm scalar/cflags
```

Down from 5,853,625 to 1,350,245, under a quarter. `-ffast-math` is a bundle. It lets the
compiler reorder floating-point arithmetic and also assume there are no NaNs or infinities
and that signed zero does not matter. That can change results, and it can break code that
checks for NaN. It is a decision about your numbers, not a free speed-up, and it applies to
the whole translation unit. Often the better tool is the one in the next section, doing
the reordering yourself, only where you have decided it is fine.

```quiz
id: why-float-not-vectorized
question: "At -O2, Clang building for x86-64 leaves a `float` sum loop scalar but vectorizes the same loop over `int16_t`. Why?"
options:
  - text: "Floating-point addition is not associative, so vectorizing would change the order of additions and could change the result."
    correct: true
    why: "Integer sums are exact in any order. Float sums round at each step, so a reordering can change the last bits and the compiler may not do it unasked."
  - text: "The CPU has no packed float instructions."
    why: "It does. mulps and addps are packed float instructions, and the fast-math build uses them."
  - text: "Float arrays are always misaligned."
    why: "Alignment is not the obstacle. The reduction order is."
  - text: "-O2 never vectorizes anything."
    why: "It vectorized the integer loop at the same level. The blocker is specific to the float reduction."
explain: "A vectorized reduction changes the order the elements are added. For integers that is harmless, but for floats it can change the answer, so the compiler needs permission such as -ffast-math."
```

```quiz
id: trace-mulps-addss
question: "GCC's x86-64 -O2 loop for the float dot product contains `mulps xmm1, xmm3` followed by four `addss` instructions on `xmm0`. What does that tell you?"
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
explain: "Packed mulps with scalar addss is the signature of an in-order floating-point reduction. The independent multiplies vectorize, and the dependent adds cannot be reordered."
```

## Writing SIMD yourself

When the compiler will not reorder and you decide it is safe, write the lanes yourself.
The most portable way is GCC and Clang's *vector extension*. A type declared with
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
without assuming it is 16-byte aligned. A plain cast of `a + i` to `v4 *` would promise an
alignment the array may not have, and breaks the aliasing rules the
[[undefined-behavior-and-the-optimizer]] module covered. At `-O2` the `memcpy` compiles to a single
unaligned load. After the loop, the four partial sums are combined, and a short scalar loop
handles the leftover `n % 4` elements, the same tail the compiler writes for itself.

The loop adds in four interleaved groups, so on non-integer data the last bits may differ from the
scalar loop's. That is the decision `-ffast-math` makes silently and you make here on
purpose. In a folder called `simd/`:

```console
$ cy-count simd
1350844
$ ./simd/prog
10240000
$ objdump -d --no-show-raw-insn simd/prog | sed -n '/<fdot>:/,/ret/p' | grep -E 'fmul|fadd' | head -2
 8e8:	fmul	v3.4s, v4.4s, v3.4s
 8ec:	fadd	v1.4s, v1.4s, v3.4s
$ cy-asm simd/fdot.c | grep -cE 'mulps|addps'
10
```

1,350,844 instructions against 5,853,625, under a quarter and level with the
`-O3 -ffast-math` build, with the same printed total and no flags at all. On the Arm host
the four lanes became NEON's packed `fmul` and `fadd`, where `.4s` means four single
floats in a 128-bit `v` register, and `cy-asm`
shows the x86-64 build uses packed `mulps` and `addps`. One source, both targets.

The same loop written with x86 *intrinsics*, which are C functions that map one to one onto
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

`__m128` is the 128-bit register type, `_mm_loadu_ps` is an unaligned load, and `_mm_mul_ps`
and `_mm_add_ps` are `mulps` and `addps`. In an `intrin/` folder it compiles to the same
x86-64 instructions, and `cy-asm intrin/fdot.c | grep -cE 'mulps|addps'` prints `10` as
well. The difference is portability. The vector extension builds on x86-64 and arm64 and
picks the right instructions, while `<immintrin.h>` exists only for x86, so on the Arm host
the same folder does not build:

```console
$ cy-count intrin
build failed: error
$ gcc -std=c23 -O2 -c intrin/fdot.c -o /dev/null 2>&1 | head -3
intrin/fdot.c:1:10: fatal error: immintrin.h: No such file or directory
    1 | #include <immintrin.h>
      |          ^~~~~~~~~~~~~
```

An arm64 build needs a separate version, written with NEON intrinsics from
`<arm_neon.h>`. Reach for the vector extension first, and for intrinsics when you need a
specific instruction the extension cannot express, behind a `#if` for the target.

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
128-bit forms used throughout this lesson. On arm64 every chip has the 128-bit NEON
registers, so the baseline build already uses them.

## Task: vectorize the float dot product by hand

The project holds the `fdot` interface from this lesson. `fdot.c` is a stub, and `ref/`
has the scalar loop to measure against.

```task
id: simd-dot
title: Write the float dot product with vector lanes
goal: |
  In `~/lab/performance/dotprod`, `fdot.c` stubs `fdot(a, b, n)` to return `0`. Write it
  so it returns the dot product of the first `n` floats of `a` and `b`, using the vector
  extension. That means a `float` vector type of four lanes, `memcpy` loads, a four-lane
  accumulator, a horizontal sum, and a scalar tail for the last `n % 4` elements.

  The checks want the right answers, including for lengths that are not a multiple of
  four, packed `mulps` and `addps` in the x86-64 assembly from `cy-asm fdot.c`, and a
  `cy-count` under 60 percent of the scalar baseline in `ref/`.
hints:
  - "`typedef float v4 __attribute__((vector_size(16)));` then `acc += x * y;` works lane by lane."
  - "Load with `memcpy(&x, a + i, sizeof x)`, which does not assume alignment."
  - "After the loop, `acc[0] + acc[1] + acc[2] + acc[3]` is the horizontal sum. Then loop over the leftover elements."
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

At `-O2`, `x != x` is the NaN test and the compiled code performs it. `ucomiss` compares
`x` with itself, and only a NaN sets the parity flag that `setnp` tests:

```console
$ cy-asm valid.c
valid:                                  # @valid
# %bb.0:
	xor	eax, eax
	ucomiss	xmm0, xmm0
	setnp	al
	ret
```

Add `-ffast-math` and the whole function becomes a constant:

```console
$ cy-asm valid.c -ffast-math
valid:                                  # @valid
# %bb.0:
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
`-mavx` or `-mavx2`. Here is `wide.c`, one 256-bit add:

```c
#include <immintrin.h>

__m256 add8(__m256 a, __m256 b) { return _mm256_add_ps(a, b); }
```

Built for x86-64 without the flag, both compilers refuse, and each words it its own way:

```console
$ x86_64-linux-gnu-gcc -std=c23 -O2 -c wide.c -o wide.o
wide.c: In function 'add8':
wide.c:3:1: warning: AVX vector return without AVX enabled changes the ABI [-Wpsabi]
    3 | __m256 add8(__m256 a, __m256 b) { return _mm256_add_ps(a, b); }
      | ^~~~~~
wide.c:3:8: note: the ABI for passing parameters with 32-byte alignment has changed in GCC 4.6
    3 | __m256 add8(__m256 a, __m256 b) { return _mm256_add_ps(a, b); }
      |        ^~~~
In file included from /usr/lib/gcc-cross/x86_64-linux-gnu/15/include/immintrin.h:43,
                 from wide.c:1:
/usr/lib/gcc-cross/x86_64-linux-gnu/15/include/avxintrin.h:131:1: error: inlining failed in call to 'always_inline' '_mm256_add_ps': target specific option mismatch
  131 | _mm256_add_ps (__m256 __A, __m256 __B)
      | ^~~~~~~~~~~~~
wide.c:3:42: note: called from here
    3 | __m256 add8(__m256 a, __m256 b) { return _mm256_add_ps(a, b); }
      |                                          ^~~~~~~~~~~~~~~~~~~
$ clang --target=x86_64-linux-gnu -std=c23 -O2 -c wide.c -o wide.o
wide.c:3:42: error: always_inline function '_mm256_add_ps' requires target feature 'avx', but would be inlined into function 'add8' that is compiled without support for 'avx'
    3 | __m256 add8(__m256 a, __m256 b) { return _mm256_add_ps(a, b); }
      |                                          ^
wide.c:3:42: error: AVX vector argument of type '__m256' (vector of 8 'float' values) without 'avx' enabled changes the ABI
2 errors generated.
```

GCC first warns that passing a 256-bit vector without AVX changes how it travels between
functions, then fails on the intrinsic with a vague "target specific option mismatch". The
`gcc-cross` in the header path is because this ran on the Arm host, and a native x86-64
GCC reads `/usr/lib/gcc/x86_64-linux-gnu/15/include` instead. Clang names the missing
feature, `avx`, directly. Then remember the cost: the binary now
needs a CPU that has it. The baseline 128-bit SSE intrinsics need no flag on x86-64.

Checking a vectorized result against the scalar one with `==`. Different summation orders
can give different last bits. In your own tests compare with a tolerance, unless, like this
task's exact small integers, every sum is exactly representable.
````
