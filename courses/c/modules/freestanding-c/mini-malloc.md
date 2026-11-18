---
id: mini-malloc
title: A mini malloc
summary: "Get a block of memory from the kernel with mmap, carve it into aligned allocations with a size header, and reuse freed blocks from a free list, all without the standard library."
minutes: 22
objectives:
  - Request anonymous memory from the kernel with the mmap system call and detect its failure
  - Implement malloc and free as a bump allocator with a size header and a free list
  - Explain what this allocator leaves out compared with a real malloc
sources:
  - title: mmap(2)
    url: https://man7.org/linux/man-pages/man2/mmap.2.html
  - title: "cppreference: Dynamic memory management"
    url: https://en.cppreference.com/w/c/memory
  - title: "System V AMD64 ABI: data representation and alignment"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
resources:
  - title: "Effective C, 2nd edition: Dynamically allocated memory"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: The contract of malloc and free that this allocator has to keep.
---

In [[memory-and-lifetimes]] you used `malloc` and `free` and learned what goes wrong
when you misuse them. You may have pictured `malloc` as something deep and
special. It is not. It is a data structure with two operations, sitting on a big block
of memory it asked the kernel for. In a freestanding program there is no `malloc`, so
here is one that fits on a page and runs.

## Where memory comes from

A process starts with its code, its stack and not much else. To get more address space it
asks the kernel, and the call that does it is `mmap`. In a program with no libc it is
a six-argument system call, which is why the last lesson showed `sys_call6`:

```c
static inline long sys_mmap(void *addr, size_t len, int prot, int flags, int fd, long off) {
    return sys_call6(SYS_mmap, (long)addr, (long)len, prot, flags, fd, off);
}
```

An **anonymous** mapping is memory backed by no file: zero-filled pages the kernel
hands over on first touch. You ask for one with `fd` of `-1`, offset `0`, and flags
`MAP_PRIVATE | MAP_ANONYMOUS`. `PROT_READ | PROT_WRITE` makes it readable and writable.
The constants come from `<sys/mman.h>`, a header of macros that works without a
library. The kernel picks the address, and `addr` of `nullptr` means "anywhere".

The result is the address of the mapping, or a negative errno as in the last lesson.
There is no `MAP_FAILED` check to borrow, but the rule is the same: a value in the top
4095 values of the address space, `-4095` to `-1`, is an error, because the kernel never
maps the last page.

```c
long r = sys_mmap(nullptr, ARENA_SIZE, PROT_READ | PROT_WRITE,
                  MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
if ((unsigned long)r > -4096UL)
    return false;
```

The comparison reads the result as unsigned so the negative errno becomes a huge number
past the threshold.

## The design: one arena, a header on each block

The allocator asks for one **arena** of 1 MiB on first use and hands out pieces of it.
Each piece is a **block**: a small header the allocator keeps, then the payload the caller
gets.

```text
arena, 1 MiB from mmap
+--------+-----------+--------+---------------+--------+------------------+
| header |  payload  | header |    payload    | header |  ... unused ...  |
| size   |  48 bytes | size   |   112 bytes   | size   |                  |
+--------+-----------+--------+---------------+--------+------------------+
         ^ returned to the caller                       ^ used marks the end of what is handed out
```

The pointer given to the caller points past the header, so `free` can find the header by
stepping back one header size. The header stores the block's size, and a `next` pointer
that is only meaningful while the block is free.

Two policies make it work.

- **Bump allocation.** A `used` counter marks the end of what has been handed out.
  A new block is carved at `used`, and `used` moves forward. It is the cheapest
  allocator there is.
- **A free list.** `mini_free` does not give anything back to the kernel. It pushes the
  block onto a singly linked list. `mini_malloc` looks there first and takes the first
  block that is big enough (**first fit**) before bumping.

Sizes are rounded up to a multiple of 16, because `malloc` must return memory aligned
for any type and 16 is what the x86-64 ABI needs. The header is exactly 16 bytes, so the
payload, which follows the header at a multiple of 16 in a page-aligned arena, stays
aligned.

## The code

```c
#include <sys/mman.h>
#include "mini_malloc.h"
#include "sys.h"

#define ARENA_SIZE (1UL << 20)
#define ALIGN 16UL

struct block {
    size_t size;
    struct block *next;
};

static unsigned char *arena;
static size_t used;
static struct block *free_list;

static bool arena_init(void) {
    long r = sys_mmap(nullptr, ARENA_SIZE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if ((unsigned long)r > -4096UL)
        return false;
    arena = (unsigned char *)r;
    return true;
}

void *mini_malloc(size_t n) {
    if (n == 0 || n > ARENA_SIZE)
        return nullptr;
    n = (n + ALIGN - 1) & ~(ALIGN - 1);

    for (struct block **link = &free_list; *link != nullptr; link = &(*link)->next) {
        struct block *b = *link;
        if (b->size >= n) {
            *link = b->next;
            return b + 1;
        }
    }

    if (arena == nullptr && !arena_init())
        return nullptr;
    if (used + sizeof(struct block) + n > ARENA_SIZE)
        return nullptr;
    struct block *b = (struct block *)(arena + used);
    used += sizeof(struct block) + n;
    b->size = n;
    return b + 1;
}

void mini_free(void *p) {
    if (p == nullptr)
        return;
    struct block *b = (struct block *)p - 1;
    b->next = free_list;
    free_list = b;
}
```

The free-list walk keeps a pointer to the *link* (`struct block **link`) rather than to
the block, so that unlinking the first block and a middle block are the same assignment,
`*link = b->next`. `b + 1` is pointer arithmetic in units of `struct block`: one header
past `b`. The test `n > ARENA_SIZE` runs before the rounding, so rounding a huge `n` up
cannot wrap around to a small number.

A program that uses it, built with the compilers you already know:

```c
#include "../mini_malloc.h"
#include "../sys.h"

[[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
    char *a = mini_malloc(100);
    char *b = mini_malloc(100);
    for (int i = 0; i < 99; i++)
        a[i] = 'a';
    a[99] = '\n';
    sys_write(1, a, 100);
    mini_free(a);
    char *c = mini_malloc(100);
    sys_exit((c == a) + 2 * (b != a));
}
```

The exit status packs two facts: bit 0 says the block freed was reused, bit 1 says two
live blocks were different.

```console
$ gcc -std=c23 -Wall -Wextra -ffreestanding -fno-stack-protector -nostdlib -static demo/alloc.c mini_malloc.c -o alloc && ./alloc; echo exit=$?
aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
exit=3
$ strace ./alloc 2>&1 >/dev/null | cut -c1-110
execve("./alloc", ["./alloc"], 0x7ffe1c10b220 /* 6 vars */) = 0
mmap(NULL, 1048576, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0) = 0x7fe35a8e9000
write(1, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"..., 100) = 100
exit_group(3)                           = ?
+++ exited with 3 +++
```

Exit 3 means both: the freed block came back, and the two live blocks were separate.
Four allocations and frees made one `mmap`. Memory came from the kernel once, and
everything after that was ordinary pointer arithmetic in the arena. That is the
essential idea of a real `malloc` too.

## What a real malloc does that this one does not

This allocator is correct but plain, and each gap is a lesson in why `malloc`
is hard:

- **No splitting.** A free 1000-byte block serves a 16-byte request and wastes 984 bytes
  of it until it is freed again. A real allocator splits the block.
- **No coalescing.** Two adjacent free blocks are never joined, so memory fragments into
  pieces too small for a large request.
- **A fixed arena.** When the 1 MiB runs out it returns `nullptr`. A real one calls
  `mmap` again or extends the heap with `brk`.
- **No thread safety.** Two threads calling `mini_malloc` at once corrupt the list.
- **No checks.** A double free puts the block on the list twice, and the two next callers
  get the same pointer, which is the bug you saw in [[memory-and-lifetimes]].

```quiz
id: mmap-failure
question: "`long r = sys_mmap(...)` returns `-12` (`ENOMEM`). What must the allocator do?"
options:
  - text: "Treat it as failure, because values from -4095 to -1 are errors, and return `nullptr` without touching `r` as a pointer."
    correct: true
    why: The kernel reports failure as a small negative number. Reading it as unsigned makes it enormous, and that comparison is the test.
  - text: "Use `r` as the arena; it is a valid address, just a high one."
    why: The top 4095 values are never valid mappings. Writing there faults, as the mistake below shows.
  - text: "Check `errno`, which the call sets."
    why: There is no errno in a program with no C library; the error comes back in the result.
  - text: "Retry once; mmap errors are always temporary."
    why: ENOMEM and EINVAL do not go away by retrying, and the real fix depends on the code.
explain: "A raw system call returns `-errno` in the same register as a success value. For `mmap`, a result in `-4095..-1` (as an unsigned value, above `-4096UL`) is an error."
```

```quiz
id: trace-reuse
question: "After `char *a = mini_malloc(100); mini_free(a); char *c = mini_malloc(100);`, how does this allocator answer the second request, and why?"
options:
  - text: "`c == a`: the 112-byte block is on the free list, and its size covers the request, so first fit returns it."
    correct: true
    why: 100 rounds up to 112, the freed block has size 112, and the free list is searched before the arena is bumped.
  - text: "`c` is new memory after `a`, because freed memory is never reused."
    why: That would be a leak. The free list exists to give blocks back to later requests.
  - text: "`c == nullptr`, because `a` was already allocated."
    why: a was freed, and there is plenty of room in the arena either way.
  - text: "`c == a + 100`, immediately after the first block."
    why: The block is aligned to 16 and has a header, and it is not placed after the old one when a free block fits.
explain: "Both requests round up to 112 bytes. `mini_free` put `a`'s block on the free list, and `mini_malloc` searches that list first, so `c` is `a`."
```

## Write the allocator

```task
id: write-malloc
title: Write mini_malloc and mini_free
goal: |
  In `~/lab/freestanding-c/mini-malloc`, `mini_malloc.c` stubs `mini_malloc` to
  return `nullptr`. `sys.h` provides `sys_mmap`, and `demo/alloc.c` is a freestanding
  program that uses the allocator.

  Implement `mini_malloc` and `mini_free` on a 1 MiB arena mapped on first use with
  one `mmap`: 16-byte aligned blocks with a header, a free list that reuses freed
  blocks, `nullptr` for a request of 0 or one that cannot fit, and a `mini_free` that
  ignores `nullptr`.
hints:
  - "Map the arena lazily on the first call, with `PROT_READ | PROT_WRITE` and `MAP_PRIVATE | MAP_ANONYMOUS`."
  - "Round the size up to a multiple of 16 and keep a 16-byte header in front of each payload."
  - "`mini_free` pushes the block's header onto a list; `mini_malloc` walks that list before it bumps."
folder: /home/learner/lab/freestanding-c/mini-malloc
setup: |
  @include shared/lib.sh
  @include shared/sys.sh
  mkdir -p /home/learner/lab/freestanding-c/mini-malloc/demo
  cd /home/learner/lab/freestanding-c/mini-malloc
  sys_full
  force mini_malloc.h <<'X'
  #ifndef MINI_MALLOC_H
  #define MINI_MALLOC_H
  #include <stddef.h>

  void *mini_malloc(size_t n);
  void mini_free(void *p);
  #endif
  X
  force demo/alloc.c <<'X'
  #include "../mini_malloc.h"
  #include "../sys.h"

  [[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
      char *a = mini_malloc(100);
      char *b = mini_malloc(100);
      for (int i = 0; i < 99; i++)
          a[i] = 'a';
      a[99] = '\n';
      sys_write(1, a, 100);
      mini_free(a);
      char *c = mini_malloc(100);
      sys_exit((c == a) + 2 * (b != a));
  }
  X
  keep mini_malloc.c <<'X'
  #include "mini_malloc.h"

  void *mini_malloc(size_t n) {
      (void)n;
      return nullptr;
  }

  void mini_free(void *p) {
      (void)p;
  }
  X
checks:
  - name: blocks are aligned, distinct and do not overlap
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-malloc <<'C'
      #include <cy/assert.h>
      #include <stdint.h>
      #include "mini_malloc.h"
      CY_TEST(blocks) {
          unsigned char *a = mini_malloc(100);
          unsigned char *b = mini_malloc(33);
          unsigned char *c = mini_malloc(1);
          CY_ASSERT(a != nullptr && b != nullptr && c != nullptr);
          CY_ASSERT(a != b && b != c && a != c);
          CY_ASSERT_EQ((uintptr_t)a % 16, 0);
          CY_ASSERT_EQ((uintptr_t)b % 16, 0);
          CY_ASSERT_EQ((uintptr_t)c % 16, 0);
          for (int i = 0; i < 100; i++) a[i] = 0xAA;
          for (int i = 0; i < 33; i++) b[i] = 0xBB;
          c[0] = 0xCC;
          for (int i = 0; i < 100; i++) CY_ASSERT_EQ(a[i], 0xAA);
          for (int i = 0; i < 33; i++) CY_ASSERT_EQ(b[i], 0xBB);
          CY_ASSERT_EQ(c[0], 0xCC);
      }
      C
    expect: ok
  - name: freed blocks are reused
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-malloc <<'C'
      #include <cy/assert.h>
      #include "mini_malloc.h"
      CY_TEST(reuse) {
          for (int i = 0; i < 100000; i++) {
              void *p = mini_malloc(64);
              CY_ASSERT(p != nullptr);
              mini_free(p);
          }
      }
      C
    expect: ok
  - name: zero, oversized and null requests
    run: |
      cy-test /home/learner/lab/freestanding-c/mini-malloc <<'C'
      #include <cy/assert.h>
      #include "mini_malloc.h"
      CY_TEST(edges) {
          CY_ASSERT(mini_malloc(0) == nullptr);
          CY_ASSERT(mini_malloc(16UL << 20) == nullptr);
          mini_free(nullptr);
          CY_ASSERT(mini_malloc(8) != nullptr);
      }
      C
    expect: ok
  - name: The freestanding demo reuses the freed block
    run: |
      cd /home/learner/lab/freestanding-c/mini-malloc
      gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static demo/alloc.c mini_malloc.c -o /tmp/mini-malloc-demo 2>&1 | head -3
      /tmp/mini-malloc-demo > /dev/null
      echo "exit=$?"
    expect: exit=3
  - name: The whole run makes exactly one mmap
    run: |
      cd /home/learner/lab/freestanding-c/mini-malloc
      gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static demo/alloc.c mini_malloc.c -o /tmp/mini-malloc-demo 2>&1 | head -3
      strace -e trace=mmap /tmp/mini-malloc-demo 2>&1 > /dev/null | grep -c '^mmap'
    expect: "1"
solution: |
  cd /home/learner/lab/freestanding-c/mini-malloc
  cat > mini_malloc.c <<'C'
  #include <sys/mman.h>
  #include "mini_malloc.h"
  #include "sys.h"

  #define ARENA_SIZE (1UL << 20)
  #define ALIGN 16UL

  struct block {
      size_t size;
      struct block *next;
  };

  static unsigned char *arena;
  static size_t used;
  static struct block *free_list;

  static bool arena_init(void) {
      long r = sys_mmap(nullptr, ARENA_SIZE, PROT_READ | PROT_WRITE,
                        MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
      if ((unsigned long)r > -4096UL)
          return false;
      arena = (unsigned char *)r;
      return true;
  }

  void *mini_malloc(size_t n) {
      if (n == 0 || n > ARENA_SIZE)
          return nullptr;
      n = (n + ALIGN - 1) & ~(ALIGN - 1);

      for (struct block **link = &free_list; *link != nullptr; link = &(*link)->next) {
          struct block *b = *link;
          if (b->size >= n) {
              *link = b->next;
              return b + 1;
          }
      }

      if (arena == nullptr && !arena_init())
          return nullptr;
      if (used + sizeof(struct block) + n > ARENA_SIZE)
          return nullptr;
      struct block *b = (struct block *)(arena + used);
      used += sizeof(struct block) + n;
      b->size = n;
      return b + 1;
  }

  void mini_free(void *p) {
      if (p == nullptr)
          return;
      struct block *b = (struct block *)p - 1;
      b->next = free_list;
      free_list = b;
  }
  C
  gcc -std=c23 -Wall -Wextra -ffreestanding -fno-stack-protector -nostdlib -static demo/alloc.c mini_malloc.c -o alloc && ./alloc > /dev/null; echo "exit=$?"
```

````mistakes
The mistake specific to a raw `mmap` is using its result without testing it. Give it
a flag combination the kernel rejects, here `MAP_ANONYMOUS` without `MAP_PRIVATE` or
`MAP_SHARED`, and the call fails with `EINVAL` while the program carries on:

```c
#include <sys/mman.h>
#include "sys.h"

[[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
    char *p = (char *)sys_mmap(nullptr, 4096, PROT_READ | PROT_WRITE, MAP_ANONYMOUS, -1, 0);
    p[0] = 'x';
    sys_exit(0);
}
```

```console
$ gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o bad bad.c && strace ./bad 2>&1
execve("./bad", ["./bad"], 0x7ffc9c6fb4a0 /* 6 vars */) = 0
mmap(NULL, 4096, PROT_READ|PROT_WRITE, MAP_FILE|MAP_ANONYMOUS, -1, 0) = -1 EINVAL (Invalid argument)
--- SIGSEGV {si_signo=SIGSEGV, si_code=SEGV_MAPERR, si_addr=0xffffffffffffffea} ---
+++ killed by SIGSEGV (core dumped) +++
```

The faulting address `0xffffffffffffffea` is `-22`, the negated `EINVAL`, used as a
pointer. `strace` tells you what failed and why; the crash alone would not. Whenever a
freestanding program faults at an address that is almost all `f`s, look for a system call
result used without a check.

Two quieter allocator bugs are worth knowing. Forgetting to round the size up to a
multiple of 16 hands out misaligned blocks, which works on x86-64 until a vector
instruction needs the alignment. And forgetting the `n > ARENA_SIZE` test before
rounding lets a request near the maximum `size_t` round up to a small number and return a
block far too small for what the caller thinks it has.
````
