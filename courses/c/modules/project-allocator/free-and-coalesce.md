---
id: free-and-coalesce
title: "Free and coalesce"
summary: "Add a footer to every block so a freed block can find its neighbour on both sides, and merge adjacent free blocks into one so the heap does not fill with small unusable holes."
minutes: 18
objectives:
  - Store a boundary tag (a footer) so the previous block is reachable in O(1)
  - Merge a freed block with free neighbours on both sides
  - Explain the external fragmentation coalescing prevents
sources:
  - title: "CS:APP, Dynamic Memory Allocation (boundary tags)"
    url: https://csapp.cs.cmu.edu/
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "The Art of Computer Programming, Vol. 1 (boundary tags)"
    url: https://www-cs-faculty.stanford.edu/~knuth/taocp.html
resources:
  - title: "Wikipedia: Fragmentation (computing)"
    url: https://en.wikipedia.org/wiki/Fragmentation_(computing)
    kind: article
    note: Internal against external fragmentation, the latter being what coalescing fights.
---

Freeing a block in the implicit list only cleared its in-use bit, which leaves a problem you can
feel. Free two neighbouring blocks and you have two small holes, not one big one. Allocate a
hundred 32-byte blocks, free them all, then ask for 2 KiB, and none of that freed memory can serve
the request, because no single hole is big enough, so the heap grows even though it is empty.
This is *external fragmentation*, free memory split into pieces too small to use. The cure is
*coalescing*, merging adjacent free blocks the moment one is freed, and doing it fast needs one
more piece of per-block bookkeeping.

## Boundary tags: a footer that mirrors the header

Merging with the block after a freed one is easy. It starts at `b + bsize(b)`, so its header is
right there. Merging with the block before is the hard direction, because nothing in `b` says how
big its predecessor is. The classic fix, Knuth's *boundary tag*, is to write the size at both ends
of every block, a header at the front and a *footer*, a copy of the header, in the last word. Then
the previous block's footer sits immediately before `b`, so its size is one read away. The footer
is 8 bytes, `FTR` in `alloc.c`:

```text
 previous block                 b
 | hdr |  ...  | ftr == hdr | hdr |  ... |
                ^ at b - 8
 read b-8 to learn the previous block's size, then step back that far
```

`bset` now writes both ends:

```c
static void bset(unsigned char *b, size_t size, int used) {
    size_t tag = size | (used ? INUSE : 0);
    *(size_t *)b = tag;                       /* header */
    *(size_t *)(b + size - FTR) = tag;        /* footer: the boundary tag */
}
```

## Merging on both sides

When a block is freed, `my_free` calls `coalesce`, which looks right, at the next header, and
left, at the previous footer, and absorbs any neighbour that is free, rewriting one larger block.
The finished function reads:

```c
static unsigned char *coalesce(unsigned char *b) {
    size_t size = bsize(b);
    unsigned char *after = b + size;
    if (after < heap_end && !inuse(after)) {          /* merge with the block after */
        size += bsize(after);
        bset(b, size, 0);
    }
    if (b > heap_base) {                               /* merge with the block before */
        size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
        unsigned char *prev = b - psize;
        if (!inuse(prev)) {
            size += psize;
            b = prev;
            bset(b, size, 0);
        }
    }
    return b;
}
```

The folder's `main.c` packs the first chunk, frees two neighbours, and asks for a block larger
than either one alone:

```c
#include <stdio.h>
#include "alloc.h"
int main(void) {
    void *fill = my_malloc(60000);           /* pack the first chunk */
    void *a = my_malloc(2000);
    void *b = my_malloc(2000);
    size_t before = my_heap_bytes();
    my_free(a);
    my_free(b);                              /* two neighbours merge into one 4000+ hole */
    void *big = my_malloc(3800);             /* bigger than either block alone */
    printf("merged hole served %s, heap grew: %s\n",
           big ? "the request" : "nothing",
           my_heap_bytes() == before ? "no" : "yes");
    my_free(big); my_free(fill);
    return 0;
}
```

With coalescing the two holes are now one, so once the task below is finished the request is
served without growing the heap:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
merged hole served the request, heap grew: no
```

Note the guards. The forward merge checks `after < heap_end`, because the last block has no block
after it. The backward merge checks `b > heap_base`, because the first block has no footer before
it to read, and reading it anyway reads whatever sits below the heap. And `psize` is masked, for
the same reason `bsize` is, because the footer carries the in-use bit too.

```quiz
id: why-footer
question: Why does every block need a footer, when the header already holds its size?
options:
  - text: So a freed block can find the size of the block immediately before it, by reading the footer just below its own header.
    correct: true
    why: Backward coalescing needs the previous block's size, and its footer sits at `b - 8`. Without it there is no constant-time way back.
  - text: The footer is a backup in case the header is corrupted.
    why: It is not redundancy for safety. It is what makes the previous block reachable for coalescing.
  - text: So the allocator can store the block's contents length separately from its capacity.
    why: The footer mirrors the header's size and flag, and it stores no separate length.
  - text: Because `free` needs the size written twice to update it atomically.
    why: There is nothing atomic here. The footer exists so the previous block's size can be read backward.
explain: Merging with the next block is easy. Merging with the previous one needs its size, and the only constant-time way to get it is a footer sitting just before the current block's header.
```

```quiz
id: coalesce-trace
question: "Three blocks sit in order A, B, C. A and C are free, and B is in use. The program frees B. After coalescing, how many free blocks cover that span?"
options:
  - text: One, because B merges with the free A before it and the free C after it into a single block.
    correct: true
    why: Freed, B joins both free neighbours, collapsing A, B and C into one block.
  - text: Three, because B only becomes free and nothing merges.
    why: Coalescing merges on both sides, so B joins A and C instead of staying separate.
  - text: Two, because B can only merge with one neighbour.
    why: The two-sided coalesce merges with both the previous and the next free block.
  - text: Two, because A and C were already one block.
    why: A and C are not adjacent until B between them is freed and merges them.
explain: B was the only in-use block between two free ones. Freeing it merges forward with C and backward with A, so the three become a single free block.
```

## Build coalescing

```task
id: implement-coalesce
title: Merge free neighbours on both sides
goal: |
  In `~/lab/project-allocator/alloc`, `bset` already writes a footer, and `my_free` calls
  `coalesce`, but `coalesce` is a stub that merges nothing. Implement it. Merge `b` with the block
  right after it, at `b + bsize(b)`, while that is below `heap_end`, if that block is free. Then
  merge with the block right before it, found through the footer at `b - FTR`, while `b` is above
  `heap_base`, if that one is free. Rewrite the merged block's header and footer with `bset`, and
  return its new start.
hints:
  - "The next block is at `b + bsize(b)`, so guard it with `after < heap_end`."
  - "The previous block's size is `*(size_t *)(b - FTR)` with the low bits masked off, and the block starts that many bytes before `b`."
  - "After each merge, `bset(b, size, 0)` rewrites both tags so the footer stays correct."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/coalesce.sh
  prepare_coalesce
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: adjacent free blocks merge into a usable larger block
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include "alloc.h"
      CY_TEST(coalesce_enables_large_reuse) {
          void *fill = my_malloc(58000);          /* eat most of the first 64 KiB chunk */
          CY_ASSERT(fill);
          void *a = my_malloc(2000);
          void *b = my_malloc(2000);              /* a and b are neighbours */
          CY_ASSERT(a && b);
          size_t h = my_heap_bytes();
          my_free(a);
          my_free(b);                             /* only merged are they big enough */
          void *big = my_malloc(4200);            /* larger than either block alone */
          CY_ASSERT(big);
          CY_ASSERT(my_heap_bytes() == h);        /* served from the merged hole, no growth */
          my_free(big); my_free(fill);
      }
      CY_TEST(no_leak_after_merges) {
          void *p[32];
          for (int i = 0; i < 32; i++) p[i] = my_malloc(64);
          for (int i = 0; i < 32; i++) my_free(p[i]);     /* all merge back together */
          void *big = my_malloc(1500);
          CY_ASSERT(big);
          my_free(big);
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

  /* Stage 3: free and coalesce with boundary tags. Each block now carries a footer, a copy of its
   * header at its last word. The footer lets a freed block find the block physically before it in
   * O(1), so freeing merges with a free neighbour on either side into one larger block. Allocation
   * is still first fit over the implicit list. */

  #define ALIGN 16u
  #define HDR   16u
  #define FTR   8u
  #define INUSE 1u
  #define MIN   32u                 /* header + footer, rounded to 16 */
  #define CHUNK (64u * 1024u)
  #define RESERVE ((size_t)256 * 1024 * 1024)

  static unsigned char *heap_base, *heap_end, *heap_cap;
  static size_t heap_managed, free_total;

  static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

  static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
  static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
  static void   bset(unsigned char *b, size_t size, int used) {
      size_t tag = size | (used ? INUSE : 0);
      *(size_t *)b = tag;                       /* header */
      *(size_t *)(b + size - FTR) = tag;        /* footer: the boundary tag */
  }
  static unsigned char *payload(unsigned char *b) { return b + HDR; }
  static unsigned char *from_payload(void *p) { return (unsigned char *)p - HDR; }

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
      return b;
  }

  /* Merge b (just freed) with a free block immediately after and immediately before it. */
  static unsigned char *coalesce(unsigned char *b) {
      size_t size = bsize(b);
      unsigned char *after = b + size;
      if (after < heap_end && !inuse(after)) {
          size += bsize(after);
          bset(b, size, 0);
      }
      if (b > heap_base) {
          size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
          unsigned char *prev = b - psize;
          if (!inuse(prev)) {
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
          free_total += size - need;
          bset(b, need, 1);
      } else {
          bset(b, size, 1);
      }
      return payload(b);
  }

  static void *small_malloc(size_t need) {
      for (unsigned char *b = heap_base; b < heap_end; b += bsize(b))
          if (!inuse(b) && bsize(b) >= need) return take(b, need);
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
      coalesce(b);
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
      size_t old = bsize(b) - HDR - FTR;
      if (old >= size) return ptr;
      void *np = my_malloc(size);
      if (!np) return NULL;
      memcpy(np, ptr, old);
      my_free(ptr);
      return np;
  }

  size_t my_heap_bytes(void) { return heap_managed; }
  size_t my_free_bytes(void) { return free_total; }
  C
  cy-build .
```

````mistakes
The footer carries the in-use bit, exactly like the header, and the backward merge is where
forgetting to mask it bites. This reads the previous block's size straight from its footer:

```c
size_t psize = *(size_t *)(b - FTR);   /* wrong: in-use bit left in */
unsigned char *prev = b - psize;
```

When the previous block is in use its footer is `size | 1`, so `psize` is one too big, `prev`
lands one byte early, and the first read through it is a misaligned `size_t` load. Put those two
lines at lines 64 and 65 of the finished `alloc.c` and build with the sanitizers `cy-test` uses:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined -fno-sanitize-recover=all -Wall -Wextra alloc.c main.c -o prog
$ ./prog
alloc.c:26:54: runtime error: load of misaligned address 0xfbffa29fffff for type 'size_t', which requires 8 byte alignment
0xfbffa29fffff: note: pointer points here
<memory cannot be printed>
```

The first `my_free(a)` looked back at `fill`, which is in use, so the footer read `fill`'s size
plus the in-use bit. `prev` landed one byte before `fill`'s block, which is the start of the heap,
so the address ends in `fff`, one byte below a page boundary, and the read in `inuse`, line 26 of
this file, hit that odd address. That byte lies below the heap, outside
anything mapped, which is why UBSan cannot show the memory around it.

Mask it: `*(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1)`. The rule from last lesson holds at both
ends of the block now, and a boundary tag is only useful once you read it the same careful way you
wrote it.
````
