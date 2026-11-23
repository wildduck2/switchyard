---
id: measuring
title: "Measuring and tuning"
summary: "Judge the allocator by two numbers that hold still from run to run: how many instructions a workload costs, compared as a ratio to a baseline, and how much of the heap is wasted free space, never by wall-clock time."
minutes: 16
objectives:
  - Compute fragmentation as free bytes over heap bytes after a workload
  - Compare instruction counts as a ratio to a shipped baseline
  - Explain why wall-clock time is the wrong measure for an allocator
sources:
  - title: "Valgrind: Cachegrind"
    url: https://valgrind.org/docs/manual/cg-manual.html
  - title: "Wikipedia: Fragmentation (computing)"
    url: https://en.wikipedia.org/wiki/Fragmentation_(computing)
  - title: "Doug Lea, A Memory Allocator"
    url: https://gee.cs.oswego.edu/dl/html/malloc.html
resources:
  - title: "Brendan Gregg: on benchmarking"
    url: https://www.brendangregg.com/blog/2014-06-09/java-cpu-sampling-using-hprof.html
    kind: article
    note: Why single-number timings mislead, and what to measure instead.
---

An allocator is finished, but "is it good?" needs numbers, and the wrong number is the obvious one.
Wall-clock time is noise. It changes with the machine's load, the CPU's frequency scaling and
whatever else is running, so a run that is 5% faster today tells you nothing. This lesson measures
the allocator two ways that hold still from run to run, so a change you make is a change you can
trust, instruction count and fragmentation.

## Fragmentation: how much of the heap is wasted

*Fragmentation* here is the fraction of the heap sitting in free blocks after a workload, free
bytes over heap bytes. The allocator already tracks both, so the workload only reads them. The
measuring program, which the task below has you write in `main.c`, allocates 4000 blocks, frees
every other one so the holes sit between live blocks, and reports the ratio with these lines:

```c
size_t heap = my_heap_bytes(), freeb = my_free_bytes();
unsigned long pct = heap ? (unsigned long)(freeb * 100 / heap) : 0;
printf("heap=%zu free=%zu frag=%lu%%\n", heap, freeb, pct);
```

```console
$ cy-run /home/learner/lab/project-allocator/alloc
heap=1179648 free=588080 frag=49%
```

Freeing every other block leaves about half the heap free but scattered, so fragmentation is near
50%, and the integer division rounds 49.85% down to 49. This number is reproducible to the byte,
because the allocator makes the same decisions for the same requests every time, which is what
makes it a measurement and not a guess. A tuning change that lowers it is a real improvement, and
one that raises it is a regression you can see.

## Instruction count as a ratio

For speed, count instructions, not seconds. `cy-count` runs the program under Cachegrind and
reports the number of instructions executed, which depends on the code and its input, not on how
busy the machine is:

```console
$ cy-count /home/learner/lab/project-allocator/alloc
2514112
$ cy-count /home/learner/lab/project-allocator/alloc
2514112
```

Identical, twice, from the same shell in the same directory. Run it from somewhere else and it
moves by a few hundred out of two and a half million, because the C library's startup reads the
working directory and the environment, far below anything a tuning change does. That stability
is what makes the count useful. You can compare two versions of the allocator and know the
difference is real. But a raw count means nothing on its own, so you compare it as a *ratio* to
a baseline you captured and shipped. The explicit-list and segregated-fits lessons did exactly
this, demanding the new design run in a fraction of the old one's count. The task's third check
holds this workload between half and one and a half times a baseline of 2503434, measured on an
x86-64 machine, so a change that bloats the instruction count fails even though the output is
still correct. This Arm machine's count is within half a percent of it.

```quiz
id: why-not-time
question: Why does this lesson measure instruction count rather than wall-clock time?
options:
  - text: Instruction count repeats almost exactly for a given program and input, so a difference between versions is real, while wall time varies with machine load and frequency scaling.
    correct: true
    why: A reproducible number means a change can be attributed to your code, and a noisy one cannot.
  - text: Instruction count is always proportional to time, so it is just a faster way to measure the same thing.
    why: They correlate loosely but not exactly, and the reason to prefer counts is reproducibility, not speed of measurement.
  - text: Wall time cannot be measured in the sandbox.
    why: It can be measured, and it is the wrong tool because it is noisy.
  - text: Instruction count includes the kernel's time and wall time does not.
    why: The choice is about reproducibility, not about what each includes.
explain: Wall time changes run to run with conditions outside your code, so it cannot tell you whether a change helped. Instruction count depends on the code and input, so it can.
```

```quiz
id: fragmentation-meaning
question: "A workload reports `heap=1179648 free=588080`. What does the roughly 50% fragmentation mean?"
options:
  - text: About half the memory obtained from the kernel is sitting in free blocks, unavailable to other programs though still held by this one.
    correct: true
    why: Free bytes over heap bytes is the share of claimed memory not in use, which is what fragmentation measures here.
  - text: Half of all allocations failed.
    why: Fragmentation is about free space within the heap, not failed allocations.
  - text: The allocator used half as much memory as it needed.
    why: It is the opposite. It holds memory that is free but not returned, which is waste, not thrift.
  - text: Half the blocks are corrupted.
    why: Fragmentation has nothing to do with corruption. It is free space scattered through the heap.
explain: "Fragmentation here is free bytes over heap bytes, the fraction of memory the allocator holds from the kernel that is free but not in use. Scattered holes between live blocks are the cause."
```

## Measure the allocator

```task
id: implement-measuring
title: Report fragmentation for a standard workload
goal: |
  In `~/lab/project-allocator/alloc`, `alloc.c` is the finished allocator, but `main.c` is a stub
  that prints `frag=0%` without doing any work. Write the measurement workload: allocate `N = 4000`
  blocks of size `(i * 37) % 496 + 16` for `i` from 0, free every other one, the even indices, then
  print `heap=<bytes> free=<bytes> frag=<free*100/heap>%` using `my_heap_bytes` and `my_free_bytes`.
  Free the rest before returning.
hints:
  - "Keep the pointers in an array so you can free the even indices after allocating all of them."
  - "`frag` is `my_free_bytes() * 100 / my_heap_bytes()`, as an integer percentage."
  - "The print line must read exactly `heap=... free=... frag=...%` on one line."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/measuring.sh
  prepare_measuring
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: the workload reports the expected heap, free bytes and fragmentation
    run: cy-run /home/learner/lab/project-allocator/alloc
    expect: heap=1179648 free=588080 frag=49%
  - name: the workload's instruction count is within the shipped baseline
    run: |
      got=$(cy-count /home/learner/lab/project-allocator/alloc)
      case "$got" in
        ''|*[!0-9]*) echo "no instruction count: $got" ;;
        *) awk -v b=2503434 -v g="$got" 'BEGIN { r = g / b; print (r >= 0.5 && r <= 1.5) ? "ok" : "off baseline" }' ;;
      esac
    expect: ok
solution: |
  cd /home/learner/lab/project-allocator/alloc
  cat > main.c <<'C'
  #include <stdio.h>
  #include "alloc.h"
  #define N 4000

  int main(void) {
      static void *p[N];
      for (int i = 0; i < N; i++) p[i] = my_malloc((size_t)((i * 37) % 496) + 16);
      for (int i = 0; i < N; i += 2) my_free(p[i]);     /* free the even half: holes between live blocks */
      size_t heap = my_heap_bytes(), freeb = my_free_bytes();
      unsigned long pct = heap ? (unsigned long)(freeb * 100 / heap) : 0;
      printf("heap=%zu free=%zu frag=%lu%%\n", heap, freeb, pct);
      for (int i = 1; i < N; i += 2) my_free(p[i]);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The tempting way to measure an allocator is to time it, and it lies. The workload finishes in about
a millisecond, below what a shell timer can resolve, so time 200 runs of it at once with zsh's
`time` keyword, in the folder after `cy-run` has built `prog`. The sandbox's zsh prints the three
times on their own lines:

```console
$ time (for i in {1..200}; do ./prog; done > /dev/null)

real	0.147s
user	0.105s
sys	0.045s
$ time (for i in {1..200}; do ./prog; done > /dev/null)

real	0.142s
user	0.096s
sys	0.049s
```

Nothing changed in the program, yet the user time moved 9% and the split between user and system
time moved with it. Report a tuning result from numbers like these and you will "improve" the
allocator by rerunning until the noise favours you. The instruction count, by contrast, was
identical both times it was shown above. Measure the thing that holds still. Compare instruction
counts as a ratio, and read fragmentation from the allocator's own accounting. Wall time is for
the end user's stopwatch, not for deciding whether a change to the code helped.
````
