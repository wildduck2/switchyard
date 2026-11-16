---
id: arena-first-look
title: A first arena
summary: Hand out many small objects by bumping a pointer through one block, free them all at once by freeing the block, and see when that model beats a malloc and free for every object.
minutes: 16
objectives:
  - Allocate from a bump arena and keep its objects aligned
  - Free a whole arena at once and know why individual frees do not apply
  - "Say when an arena fits: many objects with one shared lifetime"
sources:
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: malloc"
    url: https://en.cppreference.com/w/c/memory/malloc
  - title: "Effective C, 2nd edition: Dynamically Allocated Memory"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "Memory Allocation Strategies: linear/arena allocators"
    url: https://www.gingerbill.org/article/2019/02/08/memory-allocation-strategies-001/
    kind: article
    note: A clear walk through the bump-arena design and its variants.
---

Calling `malloc` and `free` once per object is not always the right trade. When a program
makes many small objects that all die together, the tokens of one parsed request, the nodes
of one query's tree, pairing each with its own `malloc` and remembering to `free` each is
both slow and error-prone. An **arena** (also called a region or a bump allocator) answers
this: take one big block up front, hand out pieces of it by moving a pointer forward, and
when the whole batch is done, free the one block. This lesson builds the simplest arena, a
bump allocator, because the pattern recurs through the rest of the course.

## One block, a moving offset

An arena holds a block, its capacity, and how much it has handed out. To allocate, it rounds
the current offset up to the requested alignment, checks the block has room, and returns a
pointer at that offset while advancing past it.

```c
#include <stddef.h>

typedef struct {
    unsigned char *base;   // start of the block
    size_t cap;            // total bytes
    size_t used;           // bytes handed out so far
} Arena;

Arena arena_new(size_t cap);
void *arena_alloc(Arena *a, size_t size, size_t align);
void arena_free(Arena *a);
```

```c
#include <stdlib.h>
#include "arena.h"

Arena arena_new(size_t cap) {
    return (Arena){ .base = malloc(cap), .cap = cap, .used = 0 };
}

void *arena_alloc(Arena *a, size_t size, size_t align) {
    size_t pad = (align - (a->used % align)) % align;   // round up to align
    if (a->base == nullptr || a->used + pad + size > a->cap) return nullptr;
    void *p = a->base + a->used + pad;
    a->used += pad + size;
    return p;
}

void arena_free(Arena *a) {
    free(a->base);           // one free for everything
    a->base = nullptr;
    a->used = a->cap = 0;
}
```

`arena_alloc` is the whole idea: `pad` moves `used` up to a multiple of `align` so each
object meets its alignment, the bounds check refuses to overrun the block, and `used` then
jumps past what it gave out. There is no per-object bookkeeping and no way to free one
object: allocation is a few instructions, and that is the point.

```c
#include <stdio.h>
#include "arena.h"

int main(void) {
    Arena a = arena_new(1024);
    int *x = arena_alloc(&a, sizeof *x, alignof(int));
    char *s = arena_alloc(&a, 6, alignof(char));
    *x = 42;
    s[0] = 'G'; s[1] = 'E'; s[2] = 'T'; s[3] = '\0';
    printf("x=%d s=%s used=%zu\n", *x, s, a.used);
    arena_free(&a);          // frees x and s together
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
x=42 s=GET used=10
```

Two objects came out of one block: the `int` at offset 0, the string right after it, and
`used` is 10 (4 for the `int`, nothing to pad a `char`, 6 for the string). One
`arena_free` released both. Had this been twenty thousand tokens, it would still be one
`malloc` and one `free`, with every allocation in between a pointer bump.

## When the arena is the right model

An arena trades flexibility for speed and simplicity, so it fits a particular shape of
problem.

- **Reach for it** when many objects share one lifetime: everything allocated for one
  request, one frame, one parse. You allocate freely and throw the whole arena away at the
  end, which cannot leak an individual object and cannot use-after-free one, because there
  are no individual frees to get wrong.
- **Do not reach for it** when objects come and go independently, each needing to be freed
  on its own schedule. An arena only reclaims space by resetting the whole thing, so a
  long-lived arena with churn just grows. For that, per-object `malloc` and `free`, or a
  container that owns its elements, is the right tool.

The arena's one firm rule is the flip side of its speed: you never pass an arena pointer to
`free`. The objects are slices of the arena's block, not blocks of their own, and only the
arena's own `base` goes to `free`, inside `arena_free`. Later modules build this into a real
allocator with reset, growth and nesting; here it is enough to see the bump and the single
free.

## Check yourself

```quiz
id: arena-alloc-op
question: What does a bump arena do on each allocation?
options:
  - text: Rounds its offset up to the alignment, checks for room, and returns a pointer there while advancing the offset.
    correct: true
    why: "That is the bump: align the offset, bounds-check, hand out the pointer, move past it."
  - text: Calls `malloc` for the new object and records it in a list.
    why: That is per-object allocation; an arena hands out slices of one pre-allocated block with no per-object call.
  - text: Searches a free list for a block of the right size.
    why: A bump arena keeps no free list; it only moves an offset forward.
  - text: Copies the arena to a bigger block every time.
    why: It grows the offset within the existing block; it does not copy on every allocation.
explain: A bump arena aligns and advances an offset into one block; each allocation is a few instructions with no bookkeeping.
```

```quiz
id: trace-arena-free
question: "You allocated `x` and `s` from an arena, then called `arena_free(&a)`. What is now true of `x` and `s`?"
options:
  - text: Both point into freed memory; using either after `arena_free` is a use-after-free.
    correct: true
    why: "`arena_free` released the one block both objects live in, so every pointer into it is now dangling."
  - text: "`x` is freed but `s` survives, because it was allocated later."
    why: Both are slices of the same block; freeing it invalidates both at once.
  - text: Both are still valid; `arena_free` only resets the offset.
    why: "`arena_free` calls `free` on the block, so the memory is gone, not merely reset."
  - text: You must still call `free(x)` and `free(s)` separately.
    why: Arena objects are never freed individually; `arena_free` is the only free.
explain: An arena frees everything together. After `arena_free`, every pointer handed out from it dangles.
```

```quiz
id: when-arena
question: Which workload fits a bump arena best?
options:
  - text: Many small objects built for one request and all discarded when it finishes.
    correct: true
    why: "A shared lifetime is exactly what the arena serves: allocate freely, free the whole block at the end."
  - text: A cache whose entries are added and evicted independently over hours.
    why: Independent lifetimes need independent frees; an arena only reclaims by resetting the whole block.
  - text: A single large buffer that lives for the whole program.
    why: One long-lived buffer is just one `malloc`; an arena's batching buys nothing there.
  - text: Objects that must each be freed as soon as the last reference drops.
    why: Per-object reclamation is the opposite of the arena model; use `malloc`/`free` for that.
explain: Arenas shine when a batch of objects shares one lifetime and is thrown away together.
```

## Build it yourself

```task
id: implement-bump
title: Implement the arena's bump allocator
goal: |
  In `~/lab/memory-and-lifetimes/arena`, `arena_new` and `arena_free` are written, but
  `arena_alloc` in `arena.c` is a stub that always returns `nullptr`. Implement it: round
  `used` up to `align`, refuse the request (return `nullptr`) if the block has no room,
  otherwise return a pointer at the aligned offset and advance `used` past it. The program
  should then print exactly:

  ```
  x=42 s=GET
  ```
hints:
  - "The padding to reach the next multiple of `align` is `(align - used % align) % align`."
  - "Refuse when `used + pad + size > cap`; otherwise the pointer is `base + used + pad`, and then add `pad + size` to `used`."
folder: /home/learner/lab/memory-and-lifetimes/arena
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/arena
  cd /home/learner/lab/memory-and-lifetimes/arena
  [ -f arena.h ] || cat > arena.h <<'H'
  #include <stddef.h>

  typedef struct {
      unsigned char *base;
      size_t cap;
      size_t used;
  } Arena;

  Arena arena_new(size_t cap);
  void *arena_alloc(Arena *a, size_t size, size_t align);
  void arena_free(Arena *a);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "arena.h"
  int main(void) {
      Arena a = arena_new(1024);
      int *x = arena_alloc(&a, sizeof *x, alignof(int));
      char *s = arena_alloc(&a, 4, alignof(char));
      if (x == nullptr || s == nullptr) return 1;
      *x = 42;
      s[0] = 'G'; s[1] = 'E'; s[2] = 'T'; s[3] = '\0';
      printf("x=%d s=%s\n", *x, s);
      arena_free(&a);
      return 0;
  }
  M
  [ -f arena.c ] || cat > arena.c <<'C'
  #include <stdlib.h>
  #include "arena.h"

  Arena arena_new(size_t cap) {
      return (Arena){ .base = malloc(cap), .cap = cap, .used = 0 };
  }

  void *arena_alloc(Arena *a, size_t size, size_t align) {
      (void)a; (void)size; (void)align;
      return nullptr;   /* TODO: bump the offset and return a pointer */
  }

  void arena_free(Arena *a) {
      free(a->base);
      a->base = nullptr;
      a->used = a->cap = 0;
  }
  C
checks:
  - name: two objects come out of one arena
    run: cy-run /home/learner/lab/memory-and-lifetimes/arena
    expect: "x=42 s=GET"
  - name: allocations are aligned, distinct and persistent
    run: |
      cy-test /home/learner/lab/memory-and-lifetimes/arena <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <string.h>
      #include "arena.h"
      CY_TEST(bump) {
          Arena a = arena_new(256);
          int *x = arena_alloc(&a, sizeof *x, alignof(int));
          char *s = arena_alloc(&a, 6, alignof(char));
          CY_ASSERT(x != nullptr);
          CY_ASSERT(s != nullptr);
          CY_ASSERT((uintptr_t)x % alignof(int) == 0);
          *x = 1234;
          strcpy(s, "hello");
          CY_ASSERT_EQ(*x, 1234);
          CY_ASSERT_STR(s, "hello");
          CY_ASSERT((void *)s != (void *)x);
          arena_free(&a);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-lifetimes/arena
  cat > arena.c <<'C'
  #include <stdlib.h>
  #include "arena.h"

  Arena arena_new(size_t cap) {
      return (Arena){ .base = malloc(cap), .cap = cap, .used = 0 };
  }

  void *arena_alloc(Arena *a, size_t size, size_t align) {
      size_t pad = (align - (a->used % align)) % align;
      if (a->base == nullptr || a->used + pad + size > a->cap) return nullptr;
      void *p = a->base + a->used + pad;
      a->used += pad + size;
      return p;
  }

  void arena_free(Arena *a) {
      free(a->base);
      a->base = nullptr;
      a->used = a->cap = 0;
  }
  C
  cy-build .
  ./prog
```

````mistakes
The arena's rule, never free an individual allocation, is easy to forget when the objects
look like ordinary pointers. Passing one to `free` corrupts the allocator, and valgrind
names exactly what went wrong:

```console
$ valgrind ./prog
==8106== Invalid free() / delete / delete[] / realloc()
==8106==    at 0x48538BF: free (vg_replace_malloc.c:990)
==8106==    by 0x400133B: main (bad.c:8)
==8106==  Address 0x4a92048 is 8 bytes inside a block of size 256 alloc'd
==8106==    at 0x4850858: malloc (vg_replace_malloc.c:447)
==8106==    by 0x40011A8: arena_new (arena.c:3)
```

"8 bytes inside a block of size 256 alloc'd by arena_new" is the tell: the pointer is an
interior slice of the arena's block, not a block of its own. Only `arena_free` frees, and it
frees `base`. Individual arena pointers are used and then forgotten, never freed.
````
