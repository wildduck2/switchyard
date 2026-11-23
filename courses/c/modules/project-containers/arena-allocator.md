---
id: arena-allocator
title: "An arena allocator"
summary: "Hand out many small, correctly aligned allocations by bumping a pointer through a block, chain a fresh block when one fills, and free the whole region in one pass."
minutes: 18
objectives:
  - Bump-allocate aligned blocks from a region, computing padding from the real address
  - Chain a new block when the current one is full, so the arena grows without a size limit
  - Free every block in one walk, the one place the arena returns memory
sources:
  - title: "cppreference: alignof and alignment"
    url: https://en.cppreference.com/w/c/language/_Alignof
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: flexible array member"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Memory allocation strategies: arenas"
    url: https://www.gingerbill.org/article/2019/02/08/memory-allocation-strategies-001/
    kind: article
    note: The growable arena design, with the alignment and block-chaining details worked through.
---

You met a fixed-size arena earlier in the course, one block, a bumping offset and a single free
for everything in it. It is about the fastest allocator there is, because handing out memory is
a pointer bump with no bookkeeping, and it fits any batch of objects that share a lifetime,
such as the parse of one request or the nodes of one query. The limit was that it could run
out. This container lifts that limit. When a block fills, the arena *chains* a fresh one, so it
grows without bound while keeping the bump-and-single-free model that makes it worth using. It
also gets alignment right, which the fixed arena glossed over.

## A chain of blocks, newest first

The arena holds a pointer to its newest block and a default block size. Each block is a
header, saying how big it is and how much it has used, followed by its bytes, declared as a
*flexible array member*, an array of unknown length at the end of a struct whose storage is
part of the same allocation:

```c
struct arena_block {
    struct arena_block *next;   /* the block filled before this one */
    size_t         cap;
    size_t         used;
    unsigned char  data[];      /* the bytes, right after the header */
};
```

`malloc(sizeof(struct arena_block) + cap)` allocates the header and `cap` bytes of `data` in
one block. On 64-bit Linux the header is 24 bytes, three 8-byte fields, and `data` starts right
after it. A new block points `next` at the old newest block and becomes the head, so the arena
is a singly linked stack of blocks, and the one it allocates from is always at the front.

```text
arena.head
   |
   v
[ block C ] -> [ block B ] -> [ block A ] -> nullptr
 used/cap       full           full
 (bumping here)
```

## Bump, but align the real address

Allocation bumps the head block's `used` offset forward, but first it has to satisfy the
request's *alignment*. A `long` must sit at an address that is a multiple of its alignment, or
reads and writes through the pointer are undefined. The padding to add is computed from the
absolute address of the next free byte, not from the offset alone, because the block's `data`
does not start at a multiple of every alignment. `malloc` returns 16-byte aligned memory here,
so `data`, 24 bytes in, is 8-byte aligned but not 16-byte aligned.

```c
#include <stdint.h>

void *arena_alloc(arena *a, size_t size, size_t align) {
    for (int tries = 0; tries < 2; tries++) {
        arena_block *b = a->head;
        if (b) {
            uintptr_t addr = (uintptr_t)(b->data + b->used);
            size_t pad = (size_t)((align - (addr % align)) % align);
            if (b->used + pad + size <= b->cap) {
                void *p = b->data + b->used + pad;
                b->used += pad + size;
                return p;
            }
        }
        if (!arena_add_block(a, size + align)) return nullptr;   /* full: chain a fresh block */
    }
    return nullptr;   /* a fresh block always fits size + align */
}
```

`uintptr_t` is the integer type wide enough to hold a pointer, so the address arithmetic is
well defined. The padding rounds the real address up to the next multiple of `align`, and
computing it from `used` alone would be wrong whenever `data` itself is not aligned to
`align`. If the head block has no room, `arena_add_block` chains a new one at least
`size + align` bytes large, and the loop tries once more, which always succeeds. This lesson's
demo `main.c` uses tiny 16-byte blocks so that the arena has to chain:

```c
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include "containers.h"

int main(void) {
    arena a = arena_new(16);   /* tiny blocks, so the arena has to chain */
    const char *src[] = { "eth0", "eth1", "wlan0", "lo", "docker0", "tun0" };
    char *names[6];
    for (int i = 0; i < 6; i++) {
        size_t n = strlen(src[i]) + 1;
        names[i] = arena_alloc(&a, n, alignof(char));
        memcpy(names[i], src[i], n);
    }
    long *counter = arena_alloc(&a, sizeof(long), alignof(long));
    *counter = 6;
    printf("counter %% 8 = %zu (aligned)\n", (size_t)((uintptr_t)(void *)counter % 8));
    printf("interfaces:");
    for (int i = 0; i < 6; i++) printf(" %s", names[i]);
    printf("\ncount=%ld\n", *counter);
    arena_free(&a);
    return 0;
}
```

With your `arena.c` in place, every allocation stays readable and the `long` is aligned:

```console
$ cy-run /home/learner/lab/project-containers/containers
counter % 8 = 0 (aligned)
interfaces: eth0 eth1 wlan0 lo docker0 tun0
count=6
```

The strings with their terminators are 32 bytes. `eth0`, `eth1` and `wlan0` fill the first
16-byte block exactly, `lo`, `docker0` and `tun0` fill a second, and the `long` needs a third,
so the arena chained three blocks. The names still read back intact, and the `long` landed on
an 8-byte boundary.

## One free for the whole region

Freeing an arena walks the chain and frees each block. That is the only place an arena returns
memory, and it returns all of it at once:

```c
void arena_free(arena *a) {
    arena_block *b = a->head;
    while (b) {
        arena_block *next = b->next;   /* read next before freeing b */
        free(b);
        b = next;
    }
    a->head = nullptr;
}
```

Reading `b->next` into a local before `free(b)` is the detail that matters. Once a block is
freed, reading any of its fields, `next` included, is a use-after-free. The individual
allocations are never freed, because they are slices of a block, not blocks of their own. Only
the pointers that `malloc` returned, one per block, go to `free`.

```quiz
id: why-align-address
question: Why does `arena_alloc` compute its padding from `(uintptr_t)(b->data + b->used)` rather than from `b->used` alone?
options:
  - text: The returned pointer's absolute address must meet the alignment, and `b->data` need not itself start at a multiple of every alignment.
    correct: true
    why: Alignment is a property of the real address, and padding from the offset alone is wrong whenever `data` is not already aligned to the request.
  - text: Because `b->used` is not known until run time.
    why: "`used` is known. The point is that alignment constrains the address, which combines `data`'s address and the offset."
  - text: Because `uintptr_t` arithmetic is faster than `size_t` arithmetic.
    why: Speed is not the reason. Correctness of the resulting address is.
  - text: Because the offset can be negative.
    why: "`used` is an unsigned byte count and never negative. The reason is aligning the absolute address."
explain: "Alignment constrains the actual address handed back. Since `data` may not be aligned to the requested boundary, the padding must be computed from `data + used`, not from `used` alone."
```

```quiz
id: arena-free-order-trace
question: "In `arena_free`, why read `b->next` into a local variable before calling `free(b)`?"
options:
  - text: After `free(b)`, the block's memory is released, so reading `b->next` would be a use-after-free.
    correct: true
    why: "`next` lives inside the freed block, so it must be saved before the block is freed."
  - text: Because `free` sets `b->next` to `nullptr`.
    why: "`free` makes no promise about the block's contents. The issue is that reading freed memory is undefined."
  - text: To free the blocks in reverse order.
    why: The order is newest to oldest regardless. Saving `next` is about not reading freed memory.
  - text: Because `b->next` might point back into `b`.
    why: It points at a different block. The reason to save it is that `b` itself is about to be freed.
explain: "`next` is a field inside the block being freed. Save it first, because after `free(b)` every byte of that block, including `next`, is gone."
```

## Build the growable arena

```task
id: implement-arena
title: Implement the aligned bump and block growth
goal: |
  In `~/lab/project-containers/containers`, `arena.c` has `arena_new` and `arena_free` written
  and the `struct arena_block` defined, but `arena_alloc` is a stub returning `nullptr`, and
  there is no helper to add a block. Implement them.

  - A `static arena_block *arena_add_block(arena *a, size_t min)` that `malloc`s a block with
    at least `min` bytes of `data`, using `block_size` when that is larger, links it as the new
    head, and returns it.
  - `arena_alloc` aligns the next free byte to `align` using its real address, bumps when the
    head block has room, and otherwise adds a block of at least `size + align` and tries again.

  The hidden tests make many allocations from small blocks, which forces several blocks, check
  the alignment and that every allocation stays readable, and run under the sanitizers and
  valgrind, so `arena_free` must release every block exactly once.
hints:
  - "Compute `uintptr_t addr = (uintptr_t)(b->data + b->used);` and `pad = (align - addr % align) % align;`, which needs `<stdint.h>`."
  - "A fresh block of `size + align` bytes always has room, so a two-pass loop, bump or add-then-bump, is enough."
  - "`arena_add_block` sets `b->next = a->head; a->head = b;` so the newest block is always the head."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/arena.sh
  prepare_arena
checks:
  - name: the library still builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: allocations grow across blocks, stay aligned and readable
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <string.h>
      #include "containers.h"
      CY_TEST(many_blocks_stay_aligned) {
          arena a = arena_new(64);   /* small, so growth is forced */
          long *p[100];
          for (int i = 0; i < 100; i++) {
              p[i] = arena_alloc(&a, sizeof(long), alignof(long));
              CY_ASSERT(p[i] != nullptr);
              CY_ASSERT((uintptr_t)p[i] % alignof(long) == 0);
              *p[i] = i;
          }
          for (int i = 0; i < 100; i++) CY_ASSERT_EQ(*p[i], i);   /* nothing was clobbered */
          arena_free(&a);
      }
      CY_TEST(mixed_sizes_and_alignments) {
          arena a = arena_new(32);
          char *s = arena_alloc(&a, 5, alignof(char));
          memcpy(s, "hi\0!", 5);
          int *n = arena_alloc(&a, sizeof(int), alignof(int));
          CY_ASSERT((uintptr_t)n % alignof(int) == 0);
          *n = 777;
          CY_ASSERT_STR(s, "hi");
          CY_ASSERT_EQ(*n, 777);
          arena_free(&a);
      }
      T
    expect: ok
  - name: every block is freed, no leaks
    run: cy-mem /home/learner/lab/project-containers/containers
    expect: ok
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > arena.c <<'C'
  #include <stdlib.h>
  #include <stdint.h>
  #include "containers.h"

  struct arena_block {
      struct arena_block *next;
      size_t         cap;
      size_t         used;
      unsigned char  data[];
  };

  arena arena_new(size_t block_size) {
      return (arena){ .head = nullptr, .block_size = block_size ? block_size : 4096 };
  }

  static arena_block *arena_add_block(arena *a, size_t min) {
      size_t cap = a->block_size < min ? min : a->block_size;
      arena_block *b = malloc(sizeof *b + cap);
      if (!b) return nullptr;
      b->next = a->head;
      b->cap = cap;
      b->used = 0;
      a->head = b;
      return b;
  }

  void *arena_alloc(arena *a, size_t size, size_t align) {
      for (int tries = 0; tries < 2; tries++) {
          arena_block *b = a->head;
          if (b) {
              uintptr_t addr = (uintptr_t)(b->data + b->used);
              size_t pad = (size_t)((align - (addr % align)) % align);
              if (b->used + pad + size <= b->cap) {
                  void *p = b->data + b->used + pad;
                  b->used += pad + size;
                  return p;
              }
          }
          if (!arena_add_block(a, size + align)) return nullptr;
      }
      return nullptr;
  }

  void arena_free(arena *a) {
      arena_block *b = a->head;
      while (b) {
          arena_block *next = b->next;
          free(b);
          b = next;
      }
      a->head = nullptr;
  }
  C
  cy-build .
```

````mistakes
The whole point of the growable arena is the room check. Bump only when the block has space,
and chain a new block when it does not. Drop the check and keep bumping, and the arena writes
straight past the end of its first block. To see it, copy the project with
`cp -r ~/lab/project-containers/containers ~/arbug`, replace the copy's
`if (b->used + pad + size <= b->cap) {` with a bare `{`, and replace the copy's `main.c` with
this one:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    arena a = arena_new(64);              /* room for eight longs per block */
    for (int i = 0; i < 10; i++) {
        long *n = arena_alloc(&a, sizeof *n, alignof(long));
        *n = i;                           /* the ninth write runs off the block */
    }
    arena_free(&a);
    return 0;
}
```

```console
$ cd ~/arbug
$ gcc -std=c23 -g -fsanitize=address *.c -o arbug
$ ./arbug
=================================================================
==41140==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc7f8c1e0078 at pc 0xaaaaafc816fc bp 0xffffe59b4d60 sp 0xffffe59b4d50
WRITE of size 8 at 0xfc7f8c1e0078 thread T0
    #0 0xaaaaafc816f8 in main /home/learner/arbug/main.c:8
…
0xfc7f8c1e0078 is located 0 bytes after 88-byte region [0xfc7f8c1e0020,0xfc7f8c1e0078)
allocated by thread T0 here:
    #0 0xffff8d237354 in malloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:67
    #1 0xaaaaafc811f8 in arena_add_block /home/learner/arbug/arena.c:18
    #2 0xaaaaafc813fc in arena_alloc /home/learner/arbug/arena.c:39
    #3 0xaaaaafc816d0 in main /home/learner/arbug/main.c:7
…
```

The run is from an Arm64 machine, with the C library frames and the shadow dump cut. The
88-byte region is the first block, its 24-byte header plus 64 bytes of `data`. Eight longs fill
it, and the ninth `arena_alloc` handed out the first address past it, so the write on
`main.c` line 8 is "0 bytes after" the block. `b->used + pad + size <= b->cap` is the guard.
When it fails, the answer is a fresh block, never a write past the current one.
````
