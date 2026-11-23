---
id: data-layout
title: Data layout for caches
summary: "Lay the same particles out two ways, an array of structs and a struct of arrays, and measure with cachegrind how much cache each one wastes when a loop reads a single field."
minutes: 18
objectives:
  - Contrast array-of-structs and struct-of-arrays by which bytes a loop actually pulls into the cache
  - Predict the D1 miss ratio between the two layouts from the struct size and the line size
  - Convert an array of structs to a struct of arrays and keep its interface the same
sources:
  - title: "What Every Programmer Should Know About Memory, Ulrich Drepper"
    url: https://people.freebsd.org/~lstewart/articles/cpumemory.pdf
  - title: "Valgrind manual: Cachegrind, a high-precision tracing profiler"
    url: https://valgrind.org/docs/manual/cg-manual.html
  - title: "cppreference: struct declaration"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Data-oriented design, Mike Acton (CppCon 2014)"
    url: https://www.youtube.com/watch?v=rX0ItVEVjHc
    kind: video
    note: The talk that made structure-of-arrays and hot/cold splitting a mainstream idea.
  - title: "Intel optimization manual: memory access"
    url: https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html
    kind: reference
    note: How a line fill, the prefetcher and alignment interact on x86.
---

You met a struct as a fixed layout of fields. The cache lesson showed that what matters
for speed is which bytes share a 64-byte line. Put those two facts together and a design
question appears. When a program keeps a million records, which order should their bytes
be in? The usual answer, one struct per record in an array, is also the one that wastes
the most cache when a loop wants only one field. This lesson measures that waste and
shows the layout that removes it.

## Two layouts for the same data

A particle has a position, a velocity, a mass and an id. The obvious layout is an
*array of structs*, AoS, one struct per particle, laid end to end.

```c
struct particle {
    float x, y, z;
    float vx, vy, vz;
    float mass;
    unsigned id;
};

static struct particle aos[N];
```

The alternative is a *struct of arrays*, SoA, one array per field, so all the `x` values
are together, then all the `y` values, and so on.

```c
struct particles {
    float x[N], y[N], z[N];
    float vx[N], vy[N], vz[N];
    float mass[N];
    unsigned id[N];
};

static struct particles soa;
```

Both hold exactly the same information. They differ in where each byte sits:

```text
AoS  one line (64 bytes) holds two whole particles
     | x y z vx vy vz mass id | x y z vx vy vz mass id |
       ^                         ^
       the only floats a sum of x needs

SoA  one line (64 bytes) holds sixteen x values
     | x0 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 x12 x13 x14 x15 |
```

Walking a loop that adds up every `x` makes the difference concrete. The AoS loop reads
4 useful bytes out of every 32 and drags the other 28 through the cache with them. The SoA
loop reads 4 useful bytes and the next 60 are more `x` values it will use immediately.

## Measuring it

`layout.c` puts the two loops each in its own non-inlined function so the profiler reports
them apart. The program fills both layouts with every `x` set to 1, then sums `x` using the
layout named on the command line:

```c
#include <stdio.h>
#include <string.h>

#define N 16384

struct particle {
    float x, y, z;
    float vx, vy, vz;
    float mass;
    unsigned id;
};

struct particles {
    float x[N], y[N], z[N];
    float vx[N], vy[N], vz[N];
    float mass[N];
    unsigned id[N];
};

static struct particle aos[N];
static struct particles soa;

__attribute__((noinline)) float sum_x_aos(void) {
    float total = 0;
    for (int i = 0; i < N; i++)
        total += aos[i].x;
    return total;
}

__attribute__((noinline)) float sum_x_soa(void) {
    float total = 0;
    for (int i = 0; i < N; i++)
        total += soa.x[i];
    return total;
}

int main(int argc, char **argv) {
    for (int i = 0; i < N; i++) {
        aos[i] = (struct particle){ .x = 1.0f, .mass = 1.0f, .id = (unsigned)i };
        soa.x[i] = 1.0f;
        soa.mass[i] = 1.0f;
        soa.id[i] = (unsigned)i;
    }
    printf("sizeof(struct particle) = %zu\n", sizeof(struct particle));
    bool use_soa = argc > 1 && strcmp(argv[1], "soa") == 0;
    printf("%.0f\n", use_soa ? sum_x_soa() : sum_x_aos());
    return 0;
}
```

With `N` set to 16,384, the array of structs is 512 KiB and the `x` array of the SoA is 64
KiB, both larger than a 32 KiB L1:

```console
$ gcc -std=c23 -O2 -g layout.c -o layout
$ ./layout aos
sizeof(struct particle) = 32
16384
$ ./layout soa
sizeof(struct particle) = 32
16384
```

`sizeof(struct particle)` is 32, eight 4-byte fields with no padding, so two particles fit
in a line. Same answer from both. Now the cache model, with the caches pinned as in the
last lesson:

```console
$ valgrind -q --tool=cachegrind --cache-sim=yes --I1=32768,8,64 --D1=32768,8,64 --LL=8388608,16,64 --cachegrind-out-file=cg.aos.out ./layout aos
sizeof(struct particle) = 32
16384
$ cg_annotate --show=Ir,Dr,D1mr --no-show-percs cg.aos.out | grep -E 'file:function|  sum_' | head -2
  Ir_____ Dr____ D1mr_  file:function
   65,541 16,384 8,192    sum_x_aos
$ valgrind -q --tool=cachegrind --cache-sim=yes --I1=32768,8,64 --D1=32768,8,64 --LL=8388608,16,64 --cachegrind-out-file=cg.soa.out ./layout soa
sizeof(struct particle) = 32
16384
$ cg_annotate --show=Ir,Dr,D1mr --no-show-percs cg.soa.out | grep -E 'file:function|  sum_' | head -2
  Ir_____ Dr____ D1mr_  file:function
   65,544 16,384 1,025    sum_x_soa
```

Both loops make 16,384 reads, one per particle, and run the same number of
instructions, so the program does the same logical work. The AoS loop misses 8,192 times,
one miss per two particles, because each line holds two and the loop uses 4 bytes of each
32. The SoA loop misses 1,025 times, one per sixteen `x` values plus one. That is eight
times fewer misses, and the ratio is exactly the struct size over the field size, 32
bytes divided by 4.

The rule that falls out is that the layout decides the bytes a loop pulls in, so the fraction
of each cache line you use is `field size / struct size` for an AoS loop over one field,
and close to one for an SoA loop. The more fields a record has and the fewer a loop reads,
the more SoA wins.

## When the array of structs is still right

SoA is not always better. Its win is for loops that read a few fields across many records.
If a loop uses every field of one record at a time, such as drawing one particle or
serialising it, an AoS loop gets all the bytes it needs from one or two adjacent lines,
while SoA has to touch eight separate arrays. Random access to one record, such as looking
up particle 40,000, also favours AoS, because one line holds the whole thing.

Two middle grounds are common. *Hot/cold splitting* keeps the fields a hot loop reads in
one struct and moves the rarely used ones, a name or a debug flag, into a second struct
reached by the same index. An *array of struct of arrays* stores small SoA blocks of, say,
16 records, so a line still holds a run of one field but a whole block fits in a few
lines. Pick by what the hot loop touches, and measure it, as this lesson did, instead of
guessing.

## What conversion costs you

Switching to SoA changes how code looks. `aos[i].x` becomes `soa.x[i]`, and passing a
single particle around means passing an index and the container instead of a pointer to a
struct. That is why you hide the layout behind a small interface: functions such as
`cloud_set(c, i, x, vx)` and `cloud_total_x(c)` let you change the layout later without
touching callers, which is exactly what the task below practises.

```quiz
id: soa-miss-ratio
question: "A struct has 16 `float` fields (64 bytes) and a loop reads only the first one from each element of a large array of these structs. Compared with an SoA layout where that field is its own array, how many times more D1 read misses should the AoS loop take, once the data is bigger than the cache?"
options:
  - text: "About 16 times more, because it fetches one line per element, and the SoA array serves sixteen elements per line."
    correct: true
    why: "The struct fills a whole 64-byte line, so every element is a new line, while the SoA field array packs 16 values into each line. 64 bytes divided by 4 is 16."
  - text: "About the same, because both read the same number of floats."
    why: "The number of reads is equal, but the number of lines fetched is not. A cache is charged by lines, not by reads."
  - text: "About 2 times more."
    why: "That would be the ratio for a 32-byte struct. This one is 64 bytes, twice that."
  - text: "Fewer, because the AoS loop has better locality."
    why: "A loop that skips 60 of every 64 bytes has poor spatial locality, and the SoA loop is the one that uses whole lines."
explain: "For a loop over one field the miss ratio is struct size over field size, 64 / 4 = 16. Each AoS element occupies a full line, while one SoA line holds sixteen of the field."
```

```quiz
id: when-aos-wins
question: "A render loop reads every field of one particle, its position, velocity, mass and id, before moving to the next. Which layout does this loop favour, and why?"
options:
  - text: "AoS, because one or two adjacent lines hold all of a particle's fields, while SoA touches eight separate arrays per particle."
    correct: true
    why: "When every field is used, the bytes of a record belong together. Splitting them across arrays spreads one record over many lines."
  - text: "SoA always, because it is the faster layout in every case."
    why: "SoA wins when a loop touches a few fields across many records. A loop that touches all fields of one record does not benefit."
  - text: "Neither, because layout never changes the number of cache misses."
    why: "It does, as the measurement above showed, and the loop's access pattern decides which layout wastes less."
  - text: "SoA, because it uses less memory in total."
    why: "Both layouts hold the same fields and use the same memory. The difference is arrangement, not size."
explain: "Layout should follow the access pattern. A loop that wants all of a record's fields reads one contiguous run in AoS, which is cheaper than gathering from eight arrays."
```

## Convert a cloud to struct of arrays

The task folder holds a `cloud` library with a fixed interface: create a cloud of `n`
particles, set one particle's `x` and `vx`, total all the `x` values, and free it. The
header already declares the SoA layout, a `struct cloud` that holds a pointer per field. The
functions in `cloud.c` are stubs. `ref/` keeps the AoS version that does the same job.

```task
id: cloud-soa
title: Store the cloud as a struct of arrays
goal: |
  In `~/lab/performance/cloud`, `cloud.h` declares `struct cloud` with one pointer per
  field, `x`, `y`, `z`, `vx`, `vy` and `vz`, plus the count `n`. Write `cloud.c` so that:

  - `cloud_new(n)` allocates every array for `n` particles, all zero, and returns the
    cloud, or `NULL` if allocation fails.
  - `cloud_set(c, i, x, vx)` sets particle `i`'s `x` and `vx`.
  - `cloud_total_x(c)` returns the sum of every `x`.
  - `cloud_free(c)` releases everything, and accepts `NULL`.

  The tests run under ASan and UBSan with leak checking. The second check then runs your
  program and the AoS baseline in `ref/` under the cache simulator and requires yours to
  take less than a third of its D1 read misses.
hints:
  - "One `calloc` per array works. One block of `6 * n` floats with the pointers carved out of it is tidier, and then `free(c->x)` releases all six."
  - "`cloud_total_x` should be a plain loop over `c->x`, with nothing else in it."
  - "`cy-count .` builds `./prog`. Run cachegrind with `--cache-sim=yes` on `./prog` and `ref/prog` to compare misses."
folder: /home/learner/lab/performance/cloud
setup: |
  d=/home/learner/lab/performance/cloud
  mkdir -p $d/ref
  [ -f $d/cloud.h ] || cat > $d/cloud.h <<'C'
  #ifndef CLOUD_H
  #define CLOUD_H

  /* Particles stored field by field, so a loop over one field reads one dense array. */
  struct cloud {
      int n;
      float *x, *y, *z;
      float *vx, *vy, *vz;
  };

  struct cloud *cloud_new(int n);
  void cloud_free(struct cloud *c);
  void cloud_set(struct cloud *c, int i, float x, float vx);
  float cloud_total_x(const struct cloud *c);

  #endif
  C
  [ -f $d/cloud.c ] || cat > $d/cloud.c <<'C'
  #include <stddef.h>
  #include "cloud.h"

  struct cloud *cloud_new(int n) {
      (void)n;
      return NULL;
  }

  void cloud_free(struct cloud *c) { (void)c; }

  void cloud_set(struct cloud *c, int i, float x, float vx) {
      (void)c;
      (void)i;
      (void)x;
      (void)vx;
  }

  float cloud_total_x(const struct cloud *c) {
      (void)c;
      return 0;
  }
  C
  [ -f $d/main.c ] || cat > $d/main.c <<'C'
  #include <stdio.h>
  #include "cloud.h"

  #define N 16384

  int main(void) {
      struct cloud *c = cloud_new(N);
      if (!c)
          return 1;
      for (int i = 0; i < N; i++)
          cloud_set(c, i, 1.0f, 0.5f);
      printf("%.0f\n", cloud_total_x(c));
      cloud_free(c);
      return 0;
  }
  C
  [ -f $d/ref/main.c ] || cp $d/main.c $d/ref/main.c
  [ -f $d/ref/cloud.h ] || cat > $d/ref/cloud.h <<'C'
  #ifndef CLOUD_H
  #define CLOUD_H

  struct particle {
      float x, y, z;
      float vx, vy, vz;
      float mass;
      unsigned id;
  };

  struct cloud {
      int n;
      struct particle *p;
  };

  struct cloud *cloud_new(int n);
  void cloud_free(struct cloud *c);
  void cloud_set(struct cloud *c, int i, float x, float vx);
  float cloud_total_x(const struct cloud *c);

  #endif
  C
  [ -f $d/ref/cloud.c ] || cat > $d/ref/cloud.c <<'C'
  #include <stdlib.h>
  #include "cloud.h"

  struct cloud *cloud_new(int n) {
      struct cloud *c = malloc(sizeof *c);
      if (!c)
          return NULL;
      c->p = calloc((size_t)n, sizeof *c->p);
      if (!c->p) {
          free(c);
          return NULL;
      }
      c->n = n;
      return c;
  }

  void cloud_free(struct cloud *c) {
      if (c)
          free(c->p);
      free(c);
  }

  void cloud_set(struct cloud *c, int i, float x, float vx) {
      c->p[i].x = x;
      c->p[i].vx = vx;
  }

  float cloud_total_x(const struct cloud *c) {
      float total = 0;
      for (int i = 0; i < c->n; i++)
          total += c->p[i].x;
      return total;
  }
  C
checks:
  - name: the cloud totals are right and nothing leaks
    run: |
      cy-test /home/learner/lab/performance/cloud <<'C'
      #include <cy/assert.h>
      #include <math.h>
      #include "cloud.h"
      CY_TEST(totals) {
          struct cloud *c = cloud_new(3);
          CY_ASSERT(c != NULL);
          cloud_set(c, 0, 1.0f, 9.0f);
          cloud_set(c, 1, 2.0f, 9.0f);
          cloud_set(c, 2, 4.0f, 9.0f);
          CY_ASSERT(cloud_total_x(c) == 7.0f);
          cloud_free(c);
      }
      CY_TEST(zeroed) {
          struct cloud *c = cloud_new(5);
          CY_ASSERT(c != NULL);
          CY_ASSERT(cloud_total_x(c) == 0.0f);
          cloud_free(c);
          cloud_free(NULL);
      }
      C
    expect: ok
  - name: it reads one dense array
    run: |
      @include shared/cg.sh
      d=/home/learner/lab/performance/cloud
      out=$(cy-run $d)
      [ "$out" = "16384" ] || { echo "wrong total: $out"; exit 0; }
      cy-count $d >/dev/null
      gcc -std=c23 -O2 -g $d/ref/cloud.c $d/ref/main.c -o $d/ref/prog
      a=$(d1mr $d/prog)
      b=$(d1mr $d/ref/prog)
      [ -n "$a" ] && [ $((a * 3)) -lt "$b" ] && echo ok || echo "D1 read misses: $a, baseline: $b"
    expect: ok
solution: |
  cd /home/learner/lab/performance/cloud
  cat > cloud.c <<'C'
  #include <stdlib.h>
  #include "cloud.h"

  struct cloud *cloud_new(int n) {
      struct cloud *c = malloc(sizeof *c);
      if (!c)
          return NULL;
      float *block = calloc((size_t)n * 6, sizeof *block);
      if (!block) {
          free(c);
          return NULL;
      }
      c->n = n;
      c->x = block;
      c->y = block + n;
      c->z = block + 2 * (size_t)n;
      c->vx = block + 3 * (size_t)n;
      c->vy = block + 4 * (size_t)n;
      c->vz = block + 5 * (size_t)n;
      return c;
  }

  void cloud_free(struct cloud *c) {
      if (c)
          free(c->x);
      free(c);
  }

  void cloud_set(struct cloud *c, int i, float x, float vx) {
      c->x[i] = x;
      c->vx[i] = vx;
  }

  float cloud_total_x(const struct cloud *c) {
      float total = 0;
      for (int i = 0; i < c->n; i++)
          total += c->x[i];
      return total;
  }
  C
  cy-count .
```

````mistakes
Converting to SoA but keeping a loop that reads every array. A loop that adds `x` to
`vx` for each particle touches two arrays, which is fine. A loop that reads `x`, `y`, `z`,
`vx`, `vy`, `vz` and `mass` for each particle touches seven streams. Hardware keeps only a
handful of sequential streams in flight, so past that the layout stops helping and a
plain AoS loop is the cheaper design. Measure the real loop, not the idea.

Forgetting to free the arrays in `cloud_free`. Freeing only the struct is a real leak, and
the task's tests run with the leak checker on. Cut the solution's `cloud_free` down to
`free(c)` and the task's first check reports:

```console
==110091==ERROR: LeakSanitizer: detected memory leaks
SUMMARY: AddressSanitizer: 192 byte(s) leaked in 2 allocation(s).
```

The two tests make clouds of 3 and 5 particles, and the solution carves all six arrays of
each from one block, so each test leaks one block, `6 * 3 * 4` bytes and `6 * 5 * 4` bytes,
72 and 120. Carving all the arrays from one block is also what means a single `free` for
them.

Believing the layout is free to change later. Every caller that wrote `p[i].x` has to
change to go through an index. That is why the lesson hid the layout behind `cloud_set`
and `cloud_total_x`: callers never see the choice.
````
