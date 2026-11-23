---
id: the-heap
title: "The heap, sbrk and mmap"
summary: "Ask the kernel for memory with sbrk and mmap, reserve one region, and hand slices of it out as a bump allocator: the first piece of the malloc you build across this module."
minutes: 18
objectives:
  - Get memory from the kernel with sbrk and with mmap, and say how they differ
  - Reserve one region and hand out aligned slices by bumping a pointer
  - Explain why a bump allocator cannot free a single block
sources:
  - title: "mmap(2) manual page"
    url: https://man7.org/linux/man-pages/man2/mmap.2.html
  - title: "sbrk(2) manual page"
    url: https://man7.org/linux/man-pages/man2/sbrk.2.html
  - title: "Modern C, 3rd edition: a model of address and memory"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "The Linux Programming Interface: memory allocation"
    url: https://man7.org/tlpi/
    kind: book
    note: How the heap, the program break and mmap fit together under malloc.
---

Every `malloc` you have ever called sits on top of two system calls. The C library does not
invent memory. It asks the kernel for a large chunk and then parcels that chunk out to your
program one allocation at a time. This module builds exactly that, an allocator with the same
surface as `malloc` and `free`, written from the system calls up. By the end you will
`LD_PRELOAD` it into `ls`, `python3` and `sqlite3` and watch real programs run on memory your
code handed out. This first lesson does the bottom layer, getting memory from the kernel, and
the simplest possible way to give it out.

## The library you are building

The allocator lives behind one header, `alloc.h`, the way the standard one lives behind
`<stdlib.h>`. A caller sees four names this lesson, and more later. Inside its include guard,
`alloc.h` declares:

```c
void  *my_malloc(size_t size);
void   my_free(void *ptr);
void  *my_calloc(size_t n, size_t size);
size_t my_heap_bytes(void);     /* how far into the region the heap reaches */
```

The names are prefixed `my_` so they never collide with the real `malloc` the C library still
provides. `alloc.c` holds the implementation, and a thin `main.c` exercises it. The grader
`cy-test` links `alloc.c` with a hidden test, exactly as a real caller would link the library,
so the tests call `my_malloc` directly and check what it returns.

## Two ways to ask the kernel for memory

A process starts with a fixed region of address space. To grow its heap it asks the kernel,
and Linux offers two calls.

`sbrk` moves the *program break*, the top of the process's data segment. `sbrk(n)` pushes the
break up by `n` bytes and returns the old break, a pointer to the `n` fresh bytes. It is the
classic way, and it is simple, but the break is a single global number, so `sbrk` cannot be used
safely from more than one thread, and the region it grows is one contiguous blob you can only
give back from the top.

`mmap` maps new pages straight into your address space. With `MAP_ANONYMOUS` it is not backed by
any file, just zeroed memory the kernel hands you. `mmap(NULL, n, PROT_READ | PROT_WRITE,
MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)` returns a pointer to `n` bytes, or the sentinel
`MAP_FAILED` on error. Each `mmap` is independent, you can `munmap` any of them on their own,
and it works from any thread. Modern allocators are built on `mmap` for those reasons, and so is
this one.

One trick makes the rest of the module simpler. Ask for a large region once, far more than the
program will touch, and carve allocations out of it yourself. `MAP_NORESERVE` tells the kernel
not to account for swap up front, and because the kernel only backs an anonymous page with real
memory when you first write to it, reserving 256 MiB costs almost nothing until you use it.

```text
reserve one big region with mmap, then bump a pointer through it

 heap_base            heap_end                       heap_cap
   |  in use            | free                           |
   v                    v                                v
   [####################|................................]
    <- handed out ----->
```

## A bump allocator

The simplest allocator keeps three pointers, the start of the region, the next free byte,
`heap_end`, which is the *bump pointer*, and the end. `my_malloc` rounds the request up so every
block stays *aligned*, starting at an address that is a multiple of 16, which is
`alignof(max_align_t)`, the strictest alignment any C type needs on this machine. Then it checks
there is room, hands back `heap_end`, and moves it forward. In `alloc.c` the finished function
reads:

```c
void *my_malloc(size_t size) {
    if (size == 0) return NULL;
    if (!heap_start()) return NULL;
    size_t need = roundup(size, ALIGN);        /* keep every payload 16-aligned */
    if (heap_end + need > heap_cap) return NULL;
    unsigned char *p = heap_end;
    heap_end += need;
    return p;
}
```

Because the region begins on a page boundary, which is a multiple of 16, and every `need` is a
multiple of 16, every pointer this returns is 16-aligned. The folder's `main.c` allocates a
string and an array and reports the heap:

```c
#include <stdint.h>
#include <stdio.h>
#include "alloc.h"
int main(void) {
    char *greeting = my_malloc(16);
    for (int i = 0; i < 5; i++) greeting[i] = "hello"[i];
    greeting[5] = '\0';
    int *counts = my_malloc(4 * sizeof *counts);
    for (int i = 0; i < 4; i++) counts[i] = i * i;
    printf("%s, squares %d %d %d %d\n", greeting, counts[0], counts[1], counts[2], counts[3]);
    printf("greeting 16-aligned: %s\n", (uintptr_t)greeting % 16 == 0 ? "yes" : "no");
    printf("heap now %zu bytes\n", my_heap_bytes());
    return 0;
}
```

With the task below finished, `cy-run` builds the folder and runs it:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
hello, squares 0 1 4 9
greeting 16-aligned: yes
heap now 32 bytes
```

Two 16-byte allocations make 32 bytes of heap, because the 16 bytes asked for the four `int`s
need no rounding. The data is real and writable, and the addresses are aligned. What this
allocator cannot do is give a block back. `my_free` is empty, because the only pointer it tracks
is the top of the region, and a freed block in the middle leaves no way to record the hole. That
is the problem the next lessons solve, and it is why a real allocator needs a header on every
block.

```quiz
id: sbrk-vs-mmap
question: Why does this allocator grow its heap with `mmap` rather than `sbrk`?
options:
  - text: "`mmap` maps an independent region that any thread can use and that can be unmapped on its own, while `sbrk` moves one global program break."
    correct: true
    why: The break is a single per-process value, unsafe to move from several threads, while mmap regions are independent and individually releasable.
  - text: "`sbrk` cannot return more than one page at a time."
    why: "`sbrk` can grow the break by any amount. The real differences are that it is global and contiguous."
  - text: "`mmap` memory does not need to be aligned."
    why: mmap returns page-aligned memory and sbrk returns the old break, and either way the allocator does its own rounding, so alignment is not the reason to prefer one.
  - text: "`sbrk` zeroes memory and `mmap` does not."
    why: Fresh pages from both come from the kernel filled with zeros, so zeroing is not the deciding factor.
explain: "`sbrk` moves the one program break, so it is contiguous and not thread-safe. `mmap` gives independent regions any thread can request and release, which is why real allocators build on it."
```

```quiz
id: bump-no-free
question: "A bump allocator hands out `a = my_malloc(64)` then `b = my_malloc(64)`, and the program calls `my_free(a)`. What can the allocator reclaim?"
options:
  - text: Nothing, because it only tracks the top of the region and `a` is not at the top.
    correct: true
    why: With just a bump pointer there is nowhere to record a hole in the middle, so the freed bytes cannot be reused.
  - text: "`a`'s 64 bytes, which become available for the next request."
    why: That needs a free list or header to record the hole, and a bare bump pointer has neither.
  - text: Both `a` and `b`, since freeing the first frees the region.
    why: Freeing one block says nothing about the other, and the bump allocator frees neither.
  - text: "`a`'s bytes only if `b` is freed first."
    why: Even then a bump allocator has no record of where `a` was, and reclaiming needs per-block bookkeeping.
explain: A bump pointer records only the top of the heap. A block freed in the middle leaves a hole it cannot represent, so the memory is lost until the whole region goes. Headers fix this next lesson.
```

## Build the heap

```task
id: build-the-heap
title: Reserve the region and bump a pointer
goal: |
  In `~/lab/project-allocator/alloc`, `alloc.c` has `heap_start` and `my_malloc` left as stubs.
  Fill them in:

  - `heap_start` reserves `RESERVE` bytes with `mmap`, using `PROT_READ | PROT_WRITE` and
    `MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE`. Return 0 if it fails, and otherwise set
    `heap_base`, `heap_end` and `heap_cap`, and return 1.
  - `my_malloc` hands back the current bump pointer and moves `heap_end` forward by `need`.

  The returned blocks must be distinct, 16-aligned and writable, and `my_heap_bytes` must report
  how much has been handed out.
hints:
  - "`mmap` returns `MAP_FAILED`, not `NULL`, on error, so compare against it with `==`."
  - "`heap_base`, `heap_end` and `heap_cap` are the start, the bump pointer and the end of the region."
  - "Save `heap_end`, advance it by `need`, and return the saved pointer."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/heap.sh
  prepare_heap
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: blocks are distinct, aligned, writable, and counted
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <string.h>
      #include "alloc.h"
      CY_TEST(bump_hands_out_memory) {
          void *a = my_malloc(40);
          void *b = my_malloc(40);
          CY_ASSERT(a && b && a != b);
          CY_ASSERT((uintptr_t)a % 16 == 0);
          CY_ASSERT((uintptr_t)b % 16 == 0);
          memset(a, 0xAB, 40);
          memset(b, 0xCD, 40);
          CY_ASSERT_EQ(((unsigned char *)a)[0], 0xAB);
          CY_ASSERT(my_heap_bytes() >= 96);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-allocator/alloc
  cat > alloc.c <<'C'
  #define _DEFAULT_SOURCE
  #include <stdint.h>
  #include <string.h>
  #include <sys/mman.h>
  #include "alloc.h"

  /* Stage 1: a bump allocator. One big region is reserved from the kernel with mmap, and each
   * request hands back the next slice of it. There is no per-block bookkeeping yet, so a single
   * block cannot be freed on its own; that is what the next lessons add. */

  #define ALIGN 16u
  #define RESERVE ((size_t)256 * 1024 * 1024)   /* virtual bytes reserved once, paged in on use */

  static unsigned char *heap_base;   /* start of the region */
  static unsigned char *heap_end;    /* the bump pointer: next byte to hand out */
  static unsigned char *heap_cap;    /* end of the region */

  static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

  /* Reserve the region the first time anyone allocates. */
  static int heap_start(void) {
      if (heap_base) return 1;
      void *r = mmap(NULL, RESERVE, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
      if (r == MAP_FAILED) return 0;
      heap_base = heap_end = r;
      heap_cap = heap_base + RESERVE;
      return 1;
  }

  void *my_malloc(size_t size) {
      if (size == 0) return NULL;
      if (!heap_start()) return NULL;
      size_t need = roundup(size, ALIGN);        /* keep every payload 16-aligned */
      if (heap_end + need > heap_cap) return NULL;
      unsigned char *p = heap_end;
      heap_end += need;
      return p;
  }

  void my_free(void *ptr) {
      (void)ptr;   /* a bump allocator has no way to reclaim one block */
  }

  void *my_calloc(size_t n, size_t size) {
      if (n && size > (size_t)-1 / n) return NULL;
      size_t total = n * size;
      void *p = my_malloc(total);
      if (p) memset(p, 0, total);
      return p;
  }

  size_t my_heap_bytes(void) { return (size_t)(heap_end - heap_base); }
  C
  cy-build .
```

````mistakes
`sbrk` is worth meeting, but on this course it will not even compile without help. Under the C23
standard the sandbox uses, the old Unix declarations are hidden unless you ask for them, so a bare
call is an error, even with `<unistd.h>` included. `sbrk.c` is three lines:

```c
#include <stdio.h>
#include <unistd.h>
int main(void){ void *p = sbrk(4096); printf("%p\n", p); return 0; }
```

```console
$ gcc -std=c23 -Wall -Wextra sbrk.c -o s
sbrk.c: In function 'main':
sbrk.c:3:27: error: implicit declaration of function 'sbrk' [-Wimplicit-function-declaration]
    3 | int main(void){ void *p = sbrk(4096); printf("%p\n", p); return 0; }
      |                           ^~~~
sbrk.c:3:27: error: initialization of 'void *' from 'int' makes pointer from integer without a cast [-Wint-conversion]
```

The second error shows the old C rule GCC still applies to report the first one. A function
used without a declaration is taken to return `int`, so assigning its result to a pointer is a
conversion from an integer. Compilers that accepted that code, before C99 made it invalid,
truncated the 64-bit pointer to 32 bits and turned it back into a corrupt address, with no error
at all. The fix is to define the feature-test macro `_DEFAULT_SOURCE` before the includes:

```console
$ gcc -std=c23 -D_DEFAULT_SOURCE -Wall -Wextra sbrk.c -o s
$ ./s
0xaaab21d34000
$ ./s
0xaaab203e2000
```

Each run prints a different break, because the kernel randomizes where the heap starts. That is
also why `alloc.c` starts with `#define _DEFAULT_SOURCE`, and the same macro is what makes
`mmap`'s `MAP_ANONYMOUS` and `MAP_NORESERVE` visible.
````
