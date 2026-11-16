---
id: big-blocks
title: "Big blocks on mmap"
summary: "Serve large requests with their own mmap instead of carving them from the shared heap, and give them straight back to the kernel on free, so one huge allocation never fragments the small-block heap."
minutes: 16
objectives:
  - Route requests above a threshold to a dedicated mmap
  - Free a big block with munmap, returning the pages to the kernel
  - Tell a big block from a small one by its address
sources:
  - title: "mmap(2) manual page"
    url: https://man7.org/linux/man-pages/man2/mmap.2.html
  - title: "munmap(2) manual page"
    url: https://man7.org/linux/man-pages/man2/munmap.2.html
  - title: "Doug Lea, A Memory Allocator"
    url: https://gee.cs.oswego.edu/dl/html/malloc.html
resources:
  - title: "mallopt(3): M_MMAP_THRESHOLD"
    url: https://man7.org/linux/man-pages/man3/mallopt.3.html
    kind: reference
    note: How glibc's malloc chooses the same mmap threshold this lesson adds.
---

A one-megabyte request carved out of the shared heap is a problem in two ways. It can force the heap
to grow by a whole chunk, and when it is freed its hole is so large that small allocations dribble
into it and leave slivers behind, the heap's worst fragmentation. Real allocators solve this with a
threshold: requests above it get their own **mmap**, separate from the small-block heap, and are
handed straight back to the kernel on free. glibc's `malloc` does exactly this, and so will yours.

## A mapping of its own

Above `BIG` bytes, `my_malloc` calls `big_malloc`, which maps a fresh region sized to the request
plus a header, rounded up to a page. The header still records the total size (so `free` knows how
much to unmap), but a big block needs no footer and no free-list links, because it is never split,
merged or scanned:

```c
static void *big_malloc(size_t size) {
    size_t total = roundup(size + HDR, 4096);
    void *r = mmap(NULL, total, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (r == MAP_FAILED) return NULL;
    *(size_t *)r = total | INUSE;
    return (unsigned char *)r + HDR;
}
```

Freeing one is a single `munmap`, which returns the pages to the kernel immediately, so a program
that allocates and frees large buffers gives memory back instead of hoarding it. This is a real
difference from the small heap, whose reserved region is never returned.

## Which kind is this pointer?

`free` and `realloc` must tell the two kinds apart, and the address answers it. The small heap lives
inside the one reserved region; a big block was mapped separately, so it falls outside that range:

```c
static int is_big(unsigned char *b) { return !(b >= heap_base && b < heap_cap); }
```

The kernel never places a new mapping inside an existing one, so a big block's address is always
outside `[heap_base, heap_cap)`, and the test is exact. The demo allocates one megabyte and shows the
small heap did not grow to serve it:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
big block allocated: yes
small heap grew for it: no
```

`my_heap_bytes` counts only the small-block heap, and it is unchanged, because the megabyte came
from its own mapping. That is the whole point: big and small allocations no longer share, so neither
fragments the other.

```quiz
id: why-mmap-big
question: Why serve a large request from its own mmap instead of the small-block heap?
options:
  - text: A big block in the shared heap can force the heap to grow and leaves a large hole that fragments; its own mapping can be returned to the kernel on free.
    correct: true
    why: Separating big allocations keeps them from fragmenting the small heap and lets their pages be released immediately with munmap.
  - text: mmap is faster than carving from the heap for every request.
    why: For small requests the heap is faster; mmap wins specifically for large, returnable allocations.
  - text: The small heap cannot hold blocks larger than a page.
    why: It could, by growing; the reason to use mmap is fragmentation and returning memory, not a size limit.
  - text: Big blocks do not need to be aligned.
    why: They are page-aligned by mmap; alignment is not the motivation.
explain: A large allocation in the shared heap both grows it and, once freed, leaves a hole that small allocations fragment. Its own mapping sidesteps both and can be unmapped on free, giving pages back.
```

```quiz
id: big-vs-small-test
question: How does `my_free` decide whether a pointer came from mmap or from the small-block heap?
options:
  - text: It checks whether the block's address lies outside the reserved heap region; a mapping made separately always does.
    correct: true
    why: The small heap is one contiguous reserved region, and a separate mmap lands outside it, so the address is a reliable discriminator.
  - text: It reads a flag the caller passes to free.
    why: "`free` takes only the pointer; the allocator must decide for itself from the address."
  - text: It looks the pointer up in a list of big blocks.
    why: No list is needed; the address alone tells the two apart, since big blocks are outside the heap region.
  - text: Big blocks are always at higher addresses than the heap.
    why: Their position relative to the heap is not guaranteed; what holds is that they are outside the reserved range.
explain: The small-block heap is one reserved region. A big block is a separate mapping the kernel places outside that region, so testing whether the address falls in `[heap_base, heap_cap)` distinguishes them exactly.
```

## Build big blocks

```task
id: implement-big-blocks
title: Route large requests to mmap
goal: |
  In `~/lab/project-allocator/alloc`, every request goes through the small-block heap, so a large
  one grows it and fragments it. Add big blocks:

  - A `big_malloc(size)` that maps `roundup(size + HDR, 4096)` bytes with `mmap`, writes the total
    size into the header, and returns the payload.
  - An `is_big(b)` test that is true when `b` is outside `[heap_base, heap_cap)`.
  - In `my_malloc`, send requests of `BIG` bytes or more to `big_malloc`. In `my_free` and
    `my_realloc`, handle a big block (unmap it on free; copy to a fresh allocation on realloc).

  A big allocation must not change what `my_heap_bytes` reports.
hints:
  - "`mmap(NULL, total, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)` returns the mapping or `MAP_FAILED`."
  - "Store `total | INUSE` in the header so `free` knows how many bytes to `munmap`."
  - "`is_big` is just an address range test; free a big block with one `munmap(b, total)`."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/bigblocks.sh
  prepare_bigblocks
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: a big block comes from mmap and does not grow the small heap
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <string.h>
      #include "alloc.h"
      CY_TEST(big_bypasses_small_heap) {
          void *s = my_malloc(64);
          (void)s;
          size_t h = my_heap_bytes();
          void *big = my_malloc(1 << 20);          /* 1 MiB */
          CY_ASSERT(big != NULL);
          CY_ASSERT((uintptr_t)big % 16 == 0);
          memset(big, 7, 1 << 20);
          CY_ASSERT(my_heap_bytes() == h);         /* came from mmap, not the small heap */
          my_free(big);
      }
      CY_TEST(big_realloc_keeps_data) {
          unsigned char *p = my_malloc(1 << 20);
          for (int i = 0; i < 1000; i++) p[i] = (unsigned char)i;
          p = my_realloc(p, (1 << 20) + 4096);
          CY_ASSERT(p);
          for (int i = 0; i < 1000; i++) CY_ASSERT_EQ(p[i], (unsigned char)i);
          my_free(p);
      }
      T
    expect: ok
  - name: no leaks across big allocation and free
    run: cy-mem /home/learner/lab/project-allocator/alloc
    expect: ok
solution: |
  cd /home/learner/lab/project-allocator/alloc
  cat > alloc.c <<'C'
  #define _DEFAULT_SOURCE
  #include <stdint.h>
  #include <string.h>
  #include <sys/mman.h>
  #include "alloc.h"

  /* Every block is a multiple of 16 bytes, so every payload is 16-aligned:
   *   [0..8)    size_t header: total block size, with the low bit set when in use
   *   [16..)    payload (16-aligned). While free, its first 16 bytes hold next, prev
   *   [S-8..S)  size_t footer: a copy of the header, the boundary tag coalescing reads */

  #define ALIGN 16u
  #define HDR   16u                 /* reserved before the payload, to keep it 16-aligned */
  #define FTR   8u
  #define INUSE 1u
  #define MIN   48u                 /* HDR + two link pointers + FTR, rounded to 16 */
  #define CHUNK (64u * 1024u)       /* grow the small heap in 64 KiB steps */
  #define RESERVE ((size_t)256 * 1024 * 1024)
  #define BIG   (128u * 1024u)      /* requests this large are served straight from mmap */
  #define CLASSES 12

  static unsigned char *heap_base, *heap_end, *heap_cap;
  static unsigned char *bins[CLASSES];
  static size_t heap_managed, free_total, mmap_total;

  static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

  /* header/footer */
  static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
  static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
  static void   bset(unsigned char *b, size_t size, int used) {
      size_t tag = size | (used ? INUSE : 0);
      *(size_t *)b = tag;
      *(size_t *)(b + size - FTR) = tag;
  }
  static unsigned char *payload(unsigned char *b) { return b + HDR; }
  static unsigned char *from_payload(void *p) { return (unsigned char *)p - HDR; }

  /* free-list links, kept in the payload of a free block */
  static unsigned char **lnext(unsigned char *b) { return (unsigned char **)(b + HDR); }
  static unsigned char **lprev(unsigned char *b) { return (unsigned char **)(b + HDR + sizeof(void *)); }

  static int size_class(size_t size) {
      int c = 0; size_t limit = MIN;
      while (c < CLASSES - 1 && size > limit) { limit <<= 1; c++; }
      return c;
  }
  static void bin_insert(unsigned char *b) {
      int c = size_class(bsize(b));
      *lprev(b) = NULL;
      *lnext(b) = bins[c];
      if (bins[c]) *lprev(bins[c]) = b;
      bins[c] = b;
  }
  static void bin_remove(unsigned char *b) {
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
  /* Carve more off the reserve and return it as one free block, counted in free_total, not binned. */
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

  /* Merge b (free, not binned) with any free neighbour the boundary tags make reachable. */
  static unsigned char *coalesce(unsigned char *b) {
      size_t size = bsize(b);
      unsigned char *after = b + size;
      if (after < heap_end && !inuse(after)) {
          bin_remove(after);
          size += bsize(after);
          bset(b, size, 0);
      }
      if (b > heap_base) {
          size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
          unsigned char *prev = b - psize;
          if (!inuse(prev)) {
              bin_remove(prev);
              size += psize;
              b = prev;
              bset(b, size, 0);
          }
      }
      return b;
  }

  /* b is free, not binned, counted in free_total; hand out `need` bytes and re-bin the rest. */
  static void *take(unsigned char *b, size_t need) {
      size_t size = bsize(b);
      free_total -= size;
      if (size - need >= MIN) {
          unsigned char *rest = b + need;
          bset(rest, size - need, 0);
          bin_insert(rest);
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
              if (bsize(b) >= need) { bin_remove(b); return take(b, need); }
      unsigned char *b = heap_extend(need);
      if (!b) return NULL;
      b = coalesce(b);
      return take(b, need);
  }

  /* big blocks: one mmap each, outside the reserve, so an address tells them apart */
  static int is_big(unsigned char *b) { return !(b >= heap_base && b < heap_cap); }
  static void *big_malloc(size_t size) {
      size_t total = roundup(size + HDR, 4096);
      void *r = mmap(NULL, total, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
      if (r == MAP_FAILED) return NULL;
      *(size_t *)r = total | INUSE;
      mmap_total += total;
      return (unsigned char *)r + HDR;
  }

  void *my_malloc(size_t size) {
      if (size == 0) return NULL;
      if (!heap_start()) return NULL;
      if (size >= BIG) return big_malloc(size);
      size_t need = roundup(size + HDR + FTR, ALIGN);
      if (need < MIN) need = MIN;
      return small_malloc(need);
  }

  void my_free(void *ptr) {
      if (!ptr) return;
      unsigned char *b = from_payload(ptr);
      if (is_big(b)) {
          size_t total = *(size_t *)b & ~(size_t)(ALIGN - 1);
          mmap_total -= total;
          munmap(b, total);
          return;
      }
      size_t size = bsize(b);
      bset(b, size, 0);
      free_total += size;
      b = coalesce(b);
      bin_insert(b);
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
      if (is_big(b)) {
          void *np = my_malloc(size);
          if (!np) return NULL;
          size_t old = (*(size_t *)b & ~(size_t)(ALIGN - 1)) - HDR;
          memcpy(np, ptr, old < size ? old : size);
          my_free(ptr);
          return np;
      }
      size_t need = roundup(size + HDR + FTR, ALIGN);
      if (need < MIN) need = MIN;
      size_t have = bsize(b);
      if (have >= need) return ptr;
      unsigned char *after = b + have;
      if (after < heap_end && !inuse(after) && have + bsize(after) >= need) {
          bin_remove(after);
          free_total -= bsize(after);
          size_t merged = have + bsize(after);
          if (merged - need >= MIN) {
              unsigned char *rest = b + need;
              bset(rest, merged - need, 0);
              bin_insert(rest);
              free_total += merged - need;
              bset(b, need, 1);
          } else {
              bset(b, merged, 1);
          }
          return ptr;
      }
      void *np = my_malloc(size);
      if (!np) return NULL;
      size_t old = have - HDR - FTR;
      memcpy(np, ptr, old < size ? old : size);
      my_free(ptr);
      return np;
  }

  size_t my_heap_bytes(void) { return heap_managed; }
  size_t my_free_bytes(void) { return free_total; }
  C
  cy-build .
```

````mistakes
A big block is not a heap block, and freeing it the heap way is a disaster. If `my_free` skips the
`is_big` check, it treats the mmap pointer as a small block and calls `coalesce`, which reads a
"neighbour" header just outside the mapping:

```c
unsigned char *b = from_payload(ptr);
/* missing: if (is_big(b)) { munmap(...); return; } */
size_t size = bsize(b);
coalesce(b);        /* walks off the end of the mapping */
```

The read lands on an unmapped page, and the sanitizer catches the fault:

```console
==47336==ERROR: AddressSanitizer: SEGV on unknown address 0x7be3...ff8
SUMMARY: AddressSanitizer: SEGV alloc.c:93 in coalesce
```

Every entry point that takes a user pointer, `free` and `realloc`, must ask `is_big` first and take
the mmap path. A big block has no footer and no neighbours to merge with; the only thing to do with
it is `munmap`.
````
