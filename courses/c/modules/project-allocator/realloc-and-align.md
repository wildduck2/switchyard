---
id: realloc-and-align
title: "realloc and alignment"
summary: "Grow a block in place by swallowing a free neighbour so a growing buffer need not keep moving, and guarantee every block is aligned to the strictest type the machine has."
minutes: 17
objectives:
  - Grow a block in place when a free block follows it, instead of copying
  - Fall back to allocate-copy-free only when growth in place is impossible
  - Explain why every returned block must be aligned to alignof(max_align_t)
sources:
  - title: "cppreference: realloc"
    url: https://en.cppreference.com/w/c/memory/realloc
  - title: "cppreference: max_align_t and alignof"
    url: https://en.cppreference.com/w/c/types/max_align_t
  - title: "N3220, 7.24.3 (memory management)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "realloc(3) manual page"
    url: https://man7.org/linux/man-pages/man3/realloc.3.html
    kind: reference
    note: The contract realloc must keep, preserving the contents, with the old pointer invalid after a move.
---

So far `my_realloc` has been honest but lazy. To grow a block it allocated a new one, copied the
bytes, and freed the old. That always works, but it moves data that often need not move. When the
block right after yours is free, you can grow into it and keep the same address, which matters for
a buffer that grows repeatedly, such as a string builder or a parser's token array. Without
in-place growth, every doubling copies everything again. This lesson adds that fast path, and
pins down the alignment rule the whole allocator has kept without saying so.

## Grow into the neighbour

A grow request first checks whether the block after this one is free and big enough to make up the
difference. If so, it absorbs that neighbour, unlinking it from the free list, splits off any
remainder, and returns the original pointer unmoved. In outline, with the split left for the task
below:

```c
size_t have = bsize(b);
if (have >= need) return ptr;                     /* already big enough */
unsigned char *after = b + have;
if (after < heap_end && !inuse(after) && have + bsize(after) >= need) {
    list_remove(after);
    free_total -= bsize(after);
    size_t merged = have + bsize(after);
    /* ... split off any remainder, mark b in use at `need`, return ptr ... */
    return ptr;
}
/* otherwise: allocate, copy, free, as before */
```

Only when the neighbour is in use, too small, or absent does `realloc` fall back to the copying
path. The folder's `main.c` grows a block whose neighbour it has just freed:

```c
#include <stdio.h>
#include <string.h>
#include "alloc.h"
int main(void) {
    char *buf = my_malloc(16);
    strcpy(buf, "GET /");
    void *neighbour = my_malloc(16);
    my_free(neighbour);                       /* a free block sits right after buf */
    char *grown = my_realloc(buf, 200);       /* grows into the neighbour, no move */
    printf("grew in place: %s, text kept: %s\n",
           grown == buf ? "yes" : "no", strcmp(grown, "GET /") == 0 ? "yes" : "no");
    my_free(grown);
    return 0;
}
```

Freeing `neighbour` merges it with the free rest of the chunk behind it, so a 200-byte request fits.
With the task below finished, the pointer stays put while the contents survive:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
grew in place: yes, text kept: yes
```

## Alignment is not optional

Every pointer this allocator returns is a multiple of 16. That is not an accident of the
arithmetic. It is a requirement. Each C type has an *alignment*, the address multiple it must sit
on, and the widest requirement on this machine is `alignof(max_align_t)`, which is 16. A caller may
store any type in the memory `malloc` returns, so the block must satisfy the strictest alignment,
or a program that puts, say, a `long double` or a SIMD vector there performs a misaligned access,
which is undefined behaviour and on some machines a hardware fault.

This allocator keeps the guarantee by construction. The header is 16 bytes and every block size is
a multiple of 16, so a payload, 16 bytes past a block that starts 16-aligned, is always 16-aligned.
Nothing in `realloc` is allowed to break that, which is why `need` is rounded to a multiple of 16
before anything else.

```quiz
id: realloc-in-place-when
question: "`my_realloc(p, bigger)` is called. When can it return the same pointer `p` instead of moving the data?"
options:
  - text: When the block right after p's is free and large enough that the two together cover the new size.
    correct: true
    why: Absorbing a free following block grows p in place, so the data stays where it is and the pointer is unchanged.
  - text: Whenever the new size is larger than the old one.
    why: A larger size needs more room, and it can stay in place only if a free neighbour supplies that room.
  - text: Only when the new size is smaller than the old.
    why: Shrinking can stay in place, but the interesting case here is growing into a free neighbour.
  - text: Never, because realloc must always allocate a new block.
    why: In-place growth is exactly the optimization this lesson adds for the common case.
explain: If the following block is free and the two together are at least the requested size, realloc absorbs it and returns the same pointer, avoiding a copy. Otherwise it allocates, copies and frees.
```

```quiz
id: why-align-16
question: Why must every block the allocator returns be aligned to alignof(max_align_t) (16 bytes here), not just to the size requested?
options:
  - text: The caller may store any type in the block, so it must meet the strictest alignment any type needs, which is alignof(max_align_t).
    correct: true
    why: malloc does not know the type, so it must satisfy the widest alignment, or some stored type is misaligned.
  - text: Because 16 is the cache line size.
    why: A cache line is 64 bytes on this machine and on most x86-64 ones, and 16 is the strictest type alignment, which is the real requirement.
  - text: So the header bits stay free for the in-use flag.
    why: The flag works because sizes are multiples of 16, but the reason for 16 is what the caller may store.
  - text: Only blocks larger than 16 bytes need to be aligned.
    why: Every block must be aligned, because a small block can still hold a type that needs 16-byte alignment.
explain: A general allocator does not know what the caller will store, so it must return memory aligned for the most demanding type, alignof(max_align_t). Here that is 16 bytes, which the 16-byte header and 16-multiple sizes guarantee.
```

## Build in-place growth

```task
id: implement-realloc-in-place
title: Grow a block in place when you can
goal: |
  In `~/lab/project-allocator/alloc`, `my_realloc` always allocates a new block and copies. Add the
  in-place fast path: when growing, if the block at `b + have` is below `heap_end`, not in use, and
  `have + bsize(after) >= need`, absorb it. Remove it from the free list, adjust `free_total`, and
  either split off a remainder of at least `MIN` bytes or use the whole merged block, then return the
  original pointer. Keep the allocate-copy-free path for every other case.
hints:
  - "`have` is `bsize(b)`, and the following block is at `b + have`."
  - "After absorbing, if `merged - need >= MIN`, carve the tail back out as a free block and put it back on the list, and otherwise mark the whole thing in use."
  - "Return the same `ptr` on the in-place path so the caller's pointer stays valid."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/realloc.sh
  prepare_realloc
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: realloc grows in place and preserves contents
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "alloc.h"
      CY_TEST(grow_in_place) {
          char *a = my_malloc(64);
          strcpy(a, "header");
          void *b = my_malloc(64);          /* a's immediate neighbour */
          my_free(b);                        /* now free, right after a */
          char *a2 = my_realloc(a, 200);     /* should grow into b, not move */
          CY_ASSERT(a2 == a);
          CY_ASSERT_STR(a2, "header");
          my_free(a2);
      }
      CY_TEST(move_preserves_when_forced) {
          unsigned char *p = my_malloc(32);
          for (int i = 0; i < 32; i++) p[i] = (unsigned char)(i + 1);
          void *block = my_malloc(32);       /* keep p's neighbour in use */
          p = my_realloc(p, 100000);         /* must move */
          CY_ASSERT(p);
          for (int i = 0; i < 32; i++) CY_ASSERT_EQ(p[i], (unsigned char)(i + 1));
          my_free(p); my_free(block);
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

  /* Stage 6: realloc in place and alignment. A grow first tries to swallow the free block right
   * after the current one, so a buffer that keeps growing need not keep moving. Every payload is
   * 16-aligned (alignof(max_align_t)), because the header is 16 bytes and every block is a multiple
   * of 16. */

  #define ALIGN 16u
  #define HDR   16u
  #define FTR   8u
  #define INUSE 1u
  #define MIN   48u                 /* header + two link pointers + footer, rounded to 16 */
  #define CHUNK (64u * 1024u)
  #define RESERVE ((size_t)256 * 1024 * 1024)

  static unsigned char *heap_base, *heap_end, *heap_cap;
  #define CLASSES 12
  static unsigned char *bins[CLASSES];   /* one free list per size class */
  static size_t heap_managed, free_total;

  static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

  static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
  static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
  static void   bset(unsigned char *b, size_t size, int used) {
      size_t tag = size | (used ? INUSE : 0);
      *(size_t *)b = tag;
      *(size_t *)(b + size - FTR) = tag;
  }
  static unsigned char *payload(unsigned char *b) { return b + HDR; }
  static unsigned char *from_payload(void *p) { return (unsigned char *)p - HDR; }

  static unsigned char **lnext(unsigned char *b) { return (unsigned char **)(b + HDR); }
  static unsigned char **lprev(unsigned char *b) { return (unsigned char **)(b + HDR + sizeof(void *)); }

  static int size_class(size_t size) {
      int c = 0; size_t limit = MIN;
      while (c < CLASSES - 1 && size > limit) { limit <<= 1; c++; }
      return c;
  }
  static void list_insert(unsigned char *b) {
      int c = size_class(bsize(b));
      *lprev(b) = NULL;
      *lnext(b) = bins[c];
      if (bins[c]) *lprev(bins[c]) = b;
      bins[c] = b;
  }
  static void list_remove(unsigned char *b) {
      int c = size_class(bsize(b));
      unsigned char *p = *lprev(b), *n = *lnext(b);
      if (p) *lnext(p) = n; else bins[c] = n;
      if (n) *lprev(n) = p;
  }

  static int heap_start(void) {
      if (heap_base) return 1;
      void *r = mmap(NULL, RESERVE, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
      if (r == MAP_FAILED) return 0;
      heap_base = heap_end = r;
      heap_cap = heap_base + RESERVE;
      return 1;
  }
  static unsigned char *heap_extend(size_t need) {
      size_t grow = roundup(need < CHUNK ? CHUNK : need, ALIGN);
      if (heap_end + grow > heap_cap) return NULL;
      unsigned char *b = heap_end;
      heap_end += grow;
      heap_managed += grow;
      free_total += grow;
      bset(b, grow, 0);
      return b;                       /* counted in free_total, not yet on the list */
  }

  /* Merge b (free, off the list) with free neighbours, taking each off the list as it merges. */
  static unsigned char *coalesce(unsigned char *b) {
      size_t size = bsize(b);
      unsigned char *after = b + size;
      if (after < heap_end && !inuse(after)) {
          list_remove(after);
          size += bsize(after);
          bset(b, size, 0);
      }
      if (b > heap_base) {
          size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
          unsigned char *prev = b - psize;
          if (!inuse(prev)) {
              list_remove(prev);
              size += psize;
              b = prev;
              bset(b, size, 0);
          }
      }
      return b;
  }

  static void *take(unsigned char *b, size_t need) {
      size_t size = bsize(b);
      free_total -= size;
      if (size - need >= MIN) {
          unsigned char *rest = b + need;
          bset(rest, size - need, 0);
          list_insert(rest);
          free_total += size - need;
          bset(b, need, 1);
      } else {
          bset(b, size, 1);
      }
      return payload(b);
  }

  static void *small_malloc(size_t need) {
      for (int c = size_class(need); c < CLASSES; c++)
          for (unsigned char *b = bins[c]; b; b = *lnext(b))
              if (bsize(b) >= need) { list_remove(b); return take(b, need); }
      unsigned char *b = heap_extend(need);
      if (!b) return NULL;
      b = coalesce(b);
      return take(b, need);
  }

  void *my_malloc(size_t size) {
      if (size == 0) return NULL;
      if (!heap_start()) return NULL;
      size_t need = roundup(size + HDR + FTR, ALIGN);
      if (need < MIN) need = MIN;
      return small_malloc(need);
  }

  void my_free(void *ptr) {
      if (!ptr) return;
      unsigned char *b = from_payload(ptr);
      size_t size = bsize(b);
      bset(b, size, 0);
      free_total += size;
      b = coalesce(b);
      list_insert(b);
  }

  void *my_calloc(size_t n, size_t size) {
      if (n && size > (size_t)-1 / n) return NULL;
      size_t total = n * size;
      void *p = my_malloc(total);
      if (p) memset(p, 0, total);
      return p;
  }

  void *my_realloc(void *ptr, size_t size) {
      if (!ptr) return my_malloc(size);
      if (size == 0) { my_free(ptr); return NULL; }
      unsigned char *b = from_payload(ptr);
      size_t need = roundup(size + HDR + FTR, ALIGN);
      if (need < MIN) need = MIN;
      size_t have = bsize(b);
      if (have >= need) return ptr;
      unsigned char *after = b + have;
      if (after < heap_end && !inuse(after) && have + bsize(after) >= need) {
          list_remove(after);
          free_total -= bsize(after);
          size_t merged = have + bsize(after);
          if (merged - need >= MIN) {
              unsigned char *rest = b + need;
              bset(rest, merged - need, 0);
              list_insert(rest);
              free_total += merged - need;
              bset(b, need, 1);
          } else {
              bset(b, merged, 1);
          }
          return ptr;
      }
      void *np = my_malloc(size);
      if (!np) return NULL;
      memcpy(np, ptr, have - HDR - FTR < size ? have - HDR - FTR : size);
      my_free(ptr);
      return np;
  }

  size_t my_heap_bytes(void) { return heap_managed; }
  size_t my_free_bytes(void) { return free_total; }
  C
  cy-build .
```

````mistakes
Alignment is the guarantee you only notice when it breaks. If an allocator handed back a block that
was not aligned for the widest type, a caller storing a `long double` or a wide integer there would
perform a misaligned access. `align.c` plays such an allocator, handing out a block 2 bytes off an
8-byte boundary, and stores a `long` in it:

```c
#include <stdio.h>

int main(void) {
    static long store[4];
    char *raw = (char *)store;
    long *p = (long *)(raw + 2);        /* as if an allocator returned a block 2 bytes off */
    *p = 42;
    printf("%ld\n", *p);
    return 0;
}
```

```console
$ gcc -std=c23 -g -fsanitize=undefined -Wall -Wextra align.c -o align
$ ./align
align.c:7:8: runtime error: store to misaligned address 0xaaaab17900a2 for type 'long int', which requires 8 byte alignment
0xaaaab17900a2: note: pointer points here
 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00 00
              ^
align.c:8:5: runtime error: load of misaligned address 0xaaaab17900a2 for type 'long int', which requires 8 byte alignment
0xaaaab17900a2: note: pointer points here
 00 00  00 00 2a 00 00 00 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00 00
              ^
42
```

The sanitizer reports the store and then the load, and the second note shows `2a`, the 42, now
sitting at the odd address. Without `-fno-sanitize-recover` the program carries on and prints 42,
because this Arm machine handles a plain misaligned access in hardware. The C standard promises no
such thing, and some instructions and some machines fault outright. That is why the header is 16
bytes and every block size is rounded to a multiple of 16, so the payload is always 16-aligned
without a single special case. When you add the in-place path, keep rounding `need` to the
alignment first. A block that grows to an unaligned size would hand its next neighbour an
unaligned start, and the fault would surface far from the `realloc` that caused it.
````
