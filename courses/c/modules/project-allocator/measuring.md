---
id: measuring
title: "Measuring and tuning"
summary: "Judge the allocator by two deterministic numbers: how many instructions a workload costs, compared as a ratio to a baseline, and how much of the heap is wasted free space, never by wall-clock time."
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
Wall-clock time is noise: it changes with the machine's load, the CPU's frequency scaling and the
weather in the data centre, so a run that is 5% faster today tells you nothing. This lesson measures
the allocator two ways that are *deterministic*, the same every run, so a change you make is a change
you can trust: instruction count and fragmentation.

## Fragmentation: how much of the heap is wasted

**Fragmentation** here is the fraction of the heap sitting in free blocks after a workload: free
bytes over heap bytes. The allocator already tracks both, so the workload just reads them. The
measuring program allocates thousands of blocks, frees half in a pattern that leaves holes between
live blocks, and reports the ratio:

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
50%. This number is reproducible to the byte, because the allocator is deterministic, which is what
makes it a measurement and not a guess. A tuning change that lowers it is a real improvement; one
that raises it is a regression you can see.

## Instruction count as a ratio

For speed, count *instructions*, not seconds. `cy-count` runs the program under Cachegrind and
reports the number of instructions executed, which depends only on the code and its input, not on
the machine's mood:

```console
$ cy-count /home/learner/lab/project-allocator/alloc
2503434
$ cy-count /home/learner/lab/project-allocator/alloc
2503434
```

Identical, twice. That stability is the whole point: you can compare two versions of the allocator
and know the difference is real. But a raw count means nothing on its own, so you compare it as a
**ratio** to a baseline you captured and shipped. The explicit-list and segregated-fits lessons did
exactly this, demanding the new design run in a fraction of the old one's count. The check below
holds this workload to its baseline, so a change that bloats the instruction count fails even though
the output is still correct.

```quiz
id: why-not-time
question: Why does this lesson measure instruction count rather than wall-clock time?
options:
  - text: Instruction count is deterministic for a given program and input, so a difference between versions is real; wall time varies with machine load and frequency scaling.
    correct: true
    why: A reproducible number lets you attribute a change to your code; a noisy one does not.
  - text: Instruction count is always proportional to time, so it is just a faster way to measure the same thing.
    why: They correlate loosely but not exactly; the reason to prefer counts is determinism, not speed of measurement.
  - text: Wall time cannot be measured in the sandbox.
    why: It can be measured; it is simply the wrong tool because it is noisy.
  - text: Instruction count includes the kernel's time and wall time does not.
    why: The choice is about reproducibility, not about what each includes.
explain: Wall time changes run to run with conditions outside your code, so it cannot tell you whether a change helped. Instruction count depends only on the code and input, so it can.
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
    why: "It is the opposite: it holds memory that is free but not returned, which is waste, not thrift."
  - text: Half the blocks are corrupted.
    why: Fragmentation has nothing to do with corruption; it is free space scattered through the heap.
explain: "Fragmentation here is free bytes over heap bytes: the fraction of memory the allocator holds from the kernel that is free but not in use. Scattered holes between live blocks are the cause."
```

## Measure the allocator

```task
id: implement-measuring
title: Report fragmentation for a standard workload
goal: |
  In `~/lab/project-allocator/alloc`, `alloc.c` is the finished allocator, but `main.c` is a stub
  that prints `frag=0%` without doing any work. Write the measurement workload: allocate `N = 4000`
  blocks of size `(i * 37) % 496 + 16` for `i` from 0, free every other one (the even indices), then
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
The tempting way to measure an allocator is to time it, and it lies. Run the same workload under a
timer twice and the numbers wander:

```console
$ /usr/bin/time -f '%e s' ./prog
0.21 s
$ /usr/bin/time -f '%e s' ./prog
0.18 s
```

Nothing changed in the program, yet the time moved 15%. Report a tuning result from numbers like
these and you will "improve" the allocator by rerunning until the noise favours you. The instruction
count, by contrast, was identical both times it was shown above. Measure the thing that holds still:
compare instruction counts as a ratio, and read fragmentation from the allocator's own accounting.
Wall time is for the end user's stopwatch, not for deciding whether a change to the code helped.
````
