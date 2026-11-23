---
id: segregated-fits
title: "Segregated fits"
summary: "Split the one free list into an array of lists by size class, so a request goes straight to blocks near its own size instead of scanning past many that cannot help."
minutes: 18
objectives:
  - Map a block size to a size class and keep one free list per class
  - Search from the request's class upward for the first fit
  - Show the speedup over one long list with cy-count
sources:
  - title: "CS:APP, Dynamic Memory Allocation (segregated free lists)"
    url: https://csapp.cs.cmu.edu/
  - title: "Doug Lea, A Memory Allocator"
    url: https://gee.cs.oswego.edu/dl/html/malloc.html
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "jemalloc: size classes"
    url: https://jemalloc.net/jemalloc.3.html
    kind: reference
    note: How a production allocator carves sizes into classes, the idea this lesson introduces.
---

One free list is better than scanning the whole heap, but it still has a bad case, a list full of
small free blocks that a large request must walk past, one by one, before it finds a fit or gives
up and grows the heap. The more varied the sizes, the more wrong-sized blocks a search steps over.
The fix is to stop keeping one list and keep many, a *segregated free list*, one list per *size
class*, a band of block sizes.

## Classes by powers of two

A size class is a range. This allocator uses twelve, doubling. The smallest holds blocks up to the
minimum size, the next up to twice that, and so on, with the last class catching everything larger.
In `alloc.c`, the finished `size_class` maps a size to its class by counting doublings:

```c
#define CLASSES 12
static unsigned char *bins[CLASSES];   /* one free list per size class */

static int size_class(size_t size) {
    int c = 0; size_t limit = MIN;
    while (c < CLASSES - 1 && size > limit) { limit <<= 1; c++; }
    return c;
}
```

`bins[c]` is the head of the free list for class `c`. `list_insert` and `list_remove` now compute
the class from the block's size and touch that list, so a 48-byte free block, in class 0, lives on
a different list from a 9000-byte one, in class 8, and the two never appear in each other's
searches.

## Search from the class up

A request finds its class and scans that list first, and if nothing there fits, it tries the next
larger class, and so on. In the request's own class a block can still be smaller than the
request, so the search checks each block's size. In any higher class every block is bigger than
anything the request's class holds, so the first block it meets there fits:

```c
static void *small_malloc(size_t need) {
    for (int c = size_class(need); c < CLASSES; c++)
        for (unsigned char *b = bins[c]; b; b = *lnext(b))
            if (bsize(b) >= need) { list_remove(b); return take(b, need); }
    unsigned char *b = heap_extend(need);
    if (!b) return NULL;
    b = coalesce(b);
    return take(b, need);
}
```

The folder's `main.c` builds the case one list handles badly. It frees 300 large blocks and 1500
small ones, each with a live neighbour so nothing merges, and then asks for 300 large blocks
again:

```c
#include <stdio.h>
#include "alloc.h"
#define BIGN 300
#define SMALLN 1500
/* A workload that punishes one long free list: many small free blocks that large,
 * exact-fit requests would otherwise have to scan past. Segregated fits skips them. */
int main(void) {
    static void *bigf[BIGN], *smallf[SMALLN], *keepB[BIGN], *keepS[SMALLN];
    for (int i = 0; i < BIGN; i++)   { bigf[i]   = my_malloc(2000); keepB[i] = my_malloc(16); }
    for (int i = 0; i < SMALLN; i++) { smallf[i] = my_malloc(16);   keepS[i] = my_malloc(16); }
    for (int i = 0; i < BIGN; i++)   my_free(bigf[i]);
    for (int i = 0; i < SMALLN; i++) my_free(smallf[i]);
    static void *again[BIGN];
    for (int i = 0; i < BIGN; i++) again[i] = my_malloc(2000);   /* reuse the large holes */
    int ok = 1;
    for (int i = 0; i < BIGN; i++) if (!again[i]) ok = 0;
    printf("served %d large requests from the free lists: %s\n", BIGN, ok ? "yes" : "no");
    for (int i = 0; i < BIGN; i++)   { my_free(again[i]); my_free(keepB[i]); }
    for (int i = 0; i < SMALLN; i++) my_free(keepS[i]);
    return 0;
}
```

With the task below finished, every large request succeeds:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
served 300 large requests from the free lists: yes
```

The `yes` only says no request came back `NULL`. The instruction count shows where the work went:

```console
$ cy-count /home/learner/lab/project-allocator/alloc
1559856
```

The starter, which files every block in class 0 so there is really one list, runs 3729040
instructions on this Arm machine, because each large request walks past the small free blocks
first. Segregated fits sends a 2000-byte request straight to the large classes. The task's third
check passes only if the count is under 70% of a baseline of 4193509, the one-list version
measured on an x86-64 machine, so the starter fails it and segregated fits passes.

```quiz
id: why-search-up
question: "A request's size falls in class 3. Why is it safe to take the first block found in class 4 if class 3 is empty?"
options:
  - text: Every block in class 4 is at least class 4's lower bound, which is above class 3's range, so any such block is big enough.
    correct: true
    why: Classes are ranges with rising lower bounds, so a block in a higher class is larger than anything the request needs.
  - text: Class 4 blocks are always exactly twice the request's size.
    why: They are somewhere in class 4's range, not a fixed multiple, and what matters is that the range's floor exceeds the request.
  - text: It is not safe, and the allocator must split a class-3 block.
    why: Searching upward is exactly how segregated fits serves a request when its own class is empty.
  - text: Because class 4 is sorted, so its first block is the smallest.
    why: The lists are not sorted, and correctness comes from the class floor, not from ordering.
explain: Size classes have increasing lower bounds, so any block in a higher class already exceeds the request. Searching upward from the request's class always yields a block big enough.
```

```quiz
id: segregated-cost
question: Why is segregated fits faster than one free list on a heap with many differently sized free blocks?
options:
  - text: A request scans only the lists at or above its size class, skipping the many free blocks too small to help.
    correct: true
    why: Partitioning by size means the search never steps over blocks from unrelated classes.
  - text: It uses less memory per block, so more blocks fit in cache.
    why: The per-block overhead is unchanged, and the speedup is from searching fewer blocks, not smaller ones.
  - text: It keeps every list sorted, so the search is binary.
    why: The lists are unsorted, and the gain is from partitioning into classes, not from sorted search.
  - text: It never has to grow the heap.
    why: It still grows the heap when nothing fits, and the gain is in the search, not in heap growth.
explain: One list forces a request to walk past every wrong-sized free block. Segregating by class means the search only visits blocks near the requested size, which is where the instruction count drops.
```

## Build segregated fits

```task
id: implement-segregated
title: Split the free list into size classes
goal: |
  In `~/lab/project-allocator/alloc`, the bins array, `list_insert`, `list_remove` and the
  class-aware `small_malloc` are written to call `size_class`, but `size_class` is a stub that puts
  every block in class 0, so there is still one list. Implement `size_class`. Return 0 for a
  size up to `MIN`, 1 up to `2*MIN`, and so on by doubling, capped at `CLASSES - 1`.
hints:
  - "Start with `limit = MIN` and class 0, and while the size is above `limit` and you are not at the last class, double `limit` and increment the class."
  - "The final class must catch every size larger than the rest, so stop at `CLASSES - 1`."
  - "Insertion and search both call `size_class`, so getting it right routes a block and finds it again in the same class."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/segregated.sh
  prepare_segregated
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: a freed block is found again through its size class
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include "alloc.h"
      CY_TEST(exact_class_reused) {
          void *keep1 = my_malloc(16);
          void *m = my_malloc(500);
          void *keep2 = my_malloc(16);
          (void)keep1; (void)keep2;
          my_free(m);
          void *again = my_malloc(480);     /* same class as m */
          CY_ASSERT(again == m);
          my_free(again); my_free(keep1); my_free(keep2);
      }
      T
    expect: ok
  - name: large requests skip the small free blocks (a fraction of the one-list cost)
    run: |
      got=$(cy-count /home/learner/lab/project-allocator/alloc)
      case "$got" in
        ''|*[!0-9]*) echo "no instruction count: $got" ;;
        *) awk -v b=4193509 -v g="$got" 'BEGIN { print (g * 10 < b * 7) ? "ok" : "too slow" }' ;;
      esac
    expect: ok
solution: |
  cd /home/learner/lab/project-allocator/alloc
  cat > alloc.c <<'C'
  #define _DEFAULT_SOURCE
  #include <stdint.h>
  #include <string.h>
  #include <sys/mman.h>
  #include "alloc.h"

  /* Stage 5: segregated fits. Instead of one free list, free blocks are kept on an array of lists,
   * one per size class (a range of block sizes). A request goes straight to the list for its class,
   * so it never steps over free blocks far too small or too large to serve it. */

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
The class used to insert a block and the class used to search for it must agree. A plausible-looking
off-by-one starts the search one class too high:

```c
for (int c = size_class(need) + 1; c < CLASSES; c++)   /* skips the request's own class */
```

Put that on line 116 of the finished `alloc.c`, and a freed block sitting in its exact class is
never looked at, so a matching request walks past it and takes memory from somewhere else. The
task's second check frees a 500-byte block `m` between two live 16-byte blocks and asks for 480
bytes, which falls in the same class, and fails:

```console
FAIL cy_grade_test.c:10 expected again == m
```

`cy_grade_test.c` is the test file `cy-test` builds from the check, and line 10 is its
`CY_ASSERT(again == m)`. The block `m` was freed into its class, and a request from the same class
should find it there. Searching from `size_class(need)`, not one above it, is what makes the class
that holds a block the same class that finds it.
````
