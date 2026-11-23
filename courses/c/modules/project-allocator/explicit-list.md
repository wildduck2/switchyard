---
id: explicit-list
title: "An explicit free list"
summary: "Thread the free blocks onto a doubly linked list whose links live in the free block's own payload, so allocation scans only free blocks instead of walking past every live one."
minutes: 18
objectives:
  - Store next and prev links inside a free block's unused payload
  - Allocate by scanning a free list, not the whole implicit list
  - Measure the speedup with cy-count against an implicit-list baseline
sources:
  - title: "CS:APP, Dynamic Memory Allocation (explicit free lists)"
    url: https://csapp.cs.cmu.edu/
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: malloc"
    url: https://en.cppreference.com/w/c/memory/malloc
resources:
  - title: "Doug Lea, A Memory Allocator"
    url: https://gee.cs.oswego.edu/dl/html/malloc.html
    kind: article
    note: The design notes behind dlmalloc, where explicit free lists and bins come from.
---

The implicit list has a cost that grows with the program. Every allocation walks the whole heap,
stepping over blocks that are in use and can never satisfy the request. A server that holds a
million live objects pays a million-step scan on each `malloc`. The waste is obvious once you name
it. The search touches allocated blocks, but only free blocks matter. So keep a list of just the
free ones.

## Links in the space you are not using

An *explicit free list* is a doubly linked list of the free blocks. The twist that makes it free
of overhead is where the links live. A free block's payload is, by definition, not holding
anything, so the `next` and `prev` pointers go there, in the first 16 bytes of the payload. An
in-use block uses those bytes for data, and a free block uses them for links. Nothing extra is
allocated.

```text
free block                         in-use block
 | hdr | next | prev | ... | ftr |  | hdr | caller's data ... | ftr |
        \__ links in the payload __/        \__ payload holds data __/
```

This is why the minimum block size jumped to 48 bytes. A free block must be large enough to hold a
16-byte header, two 8-byte pointers and an 8-byte footer, 40 bytes, rounded up to a multiple of 16.
The accessors in `alloc.c` read the links out of the payload:

```c
static unsigned char **lnext(unsigned char *b) { return (unsigned char **)(b + HDR); }
static unsigned char **lprev(unsigned char *b) { return (unsigned char **)(b + HDR + sizeof(void *)); }
```

`list_insert` pushes a freed block onto the front of the list, and `list_remove` unlinks it. The
important invariant is that the list holds free blocks only, each with room for its links. Every
path that makes a block in use must take it off the list first, and every path that frees one must
put it back, after coalescing.

## Allocating from the list

Allocation now scans the free list instead of the heap. The finished function reads:

```c
static void *small_malloc(size_t need) {
    for (unsigned char *b = freep; b; b = *lnext(b))
        if (bsize(b) >= need) { list_remove(b); return take(b, need); }
    unsigned char *b = heap_extend(need);
    if (!b) return NULL;
    b = coalesce(b);
    return take(b, need);
}
```

`coalesce` changed too. When it merges a neighbour, that neighbour was on the free list, so it must
be unlinked as it is absorbed. That is the one subtlety of an explicit list, and it is why
`coalesce` calls `list_remove` on each neighbour it swallows.

The payoff is measured, not felt. The folder's `main.c` keeps 3000 live blocks and frees just one,
then allocates into it:

```c
#include <stdio.h>
#include "alloc.h"
#define LIVE 3000
int main(void) {
    static void *live[LIVE];
    for (int i = 0; i < LIVE; i++) live[i] = my_malloc(32);
    void *gap = live[1000];
    my_free(gap);
    void *reuse = my_malloc(32);             /* found on the free list, not by scanning 3000 blocks */
    printf("%d live blocks; reused the freed one: %s\n", LIVE, reuse == gap ? "yes" : "no");
    for (int i = 0; i < LIVE; i++) if (i != 1000) my_free(live[i]);
    my_free(reuse);
    return 0;
}
```

On the implicit list that allocation, and all 3000 before it, walk the heap's blocks. On the
explicit list each scans only the handful of free blocks. With the task below finished, it
prints:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
3000 live blocks; reused the freed one: yes
```

`cy-count` builds the folder at `-O2` and reports the instruction count for one run under
Valgrind's cachegrind. Unlike a timing, the count repeats exactly when nothing around the program
changes, and it moves only by a few hundred instructions when the working directory or the
environment does, because the C library's startup reads them. So the difference is a hard number:

```console
$ cy-count /home/learner/lab/project-allocator/alloc
486100
```

The starter, which still walks every block, runs 36479089 instructions on this Arm machine, about
75 times as many. The task's third check compares the count against a baseline of 45499597, the
implicit-list version measured on an x86-64 machine, and passes only if the count is under a fifth
of it, so the starter fails on either architecture and the explicit list passes with plenty to
spare.

```quiz
id: where-links-live
question: Where does an explicit free list keep each free block's next and prev pointers?
options:
  - text: In the block's own payload, which is unused while the block is free.
    correct: true
    why: A free block is not holding data, so its payload is free room for the two links, and an in-use block uses those bytes for data.
  - text: In a separate array of link nodes allocated on the side.
    why: That would allocate extra memory, and the design of an intrusive list is that the links cost nothing.
  - text: In the block header, which grows to hold them.
    why: The header stays one word, and the links live in the payload so the header need not grow.
  - text: In a global hash map from block address to links.
    why: No external structure is needed, because the free block stores its own links in place.
explain: "The links are intrusive. They occupy the free block's payload, which is idle while the block is free. That is why the minimum block size must be large enough to hold two pointers."
```

```quiz
id: coalesce-and-list
question: "When `coalesce` merges a freed block with a free neighbour, what extra step does the explicit list require that the implicit list did not?"
options:
  - text: The neighbour must be removed from the free list before it is absorbed into the larger block.
    correct: true
    why: The neighbour was a separate free block on the list, and once merged it no longer exists, so its list entry must go.
  - text: The merged block must be written to disk.
    why: Nothing touches disk, and the change is to the in-memory free list.
  - text: The header must be recomputed but the footer can be left stale.
    why: Both tags are rewritten as before, and the new work is unlinking the absorbed neighbour.
  - text: The free list must be sorted by address after every merge.
    why: No sorting is required, and only the absorbed neighbour's link needs removing.
explain: An absorbed neighbour stops being its own block, so it must be unlinked from the free list. The implicit list had no list to maintain, so this step is new.
```

## Build the explicit list

```task
id: implement-explicit-list
title: Scan the free list instead of the whole heap
goal: |
  In `~/lab/project-allocator/alloc`, the free list, meaning `list_insert`, `list_remove`, the
  links, and the coalescing that maintains them, is written, but `small_malloc` still walks every block in the
  heap. Rewrite `small_malloc` to scan the free list from `freep`, following `*lnext(b)`, and take
  the first block of at least `need` bytes with `list_remove` then `take`. If none fits, grow the
  heap and use that block, as the code already does.
hints:
  - "Start at `freep` and advance with `b = *lnext(b)`, and stop at a null link."
  - "Before handing a block out, `list_remove(b)` so the list keeps only free blocks."
  - "The fallback path through `heap_extend`, `coalesce` and `take` is already correct, so leave it."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/explicit.sh
  prepare_explicit
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: allocation stays correct across many blocks
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <string.h>
      #include "alloc.h"
      CY_TEST(correct_and_distinct) {
          void *p[200];
          for (int i = 0; i < 200; i++) { p[i] = my_malloc((size_t)(i % 50) + 16); CY_ASSERT(p[i]); memset(p[i], i, (size_t)(i % 50) + 16); }
          for (int i = 0; i < 200; i += 2) my_free(p[i]);
          for (int i = 1; i < 200; i += 2) { unsigned char *q = p[i]; for (size_t k = 0; k < (size_t)(i % 50) + 16; k++) CY_ASSERT_EQ(q[k], (unsigned char)i); }
          for (int i = 0; i < 200; i += 2) { p[i] = my_malloc(16); CY_ASSERT(p[i]); }
          for (int i = 0; i < 200; i++) my_free(p[i]);
      }
      T
    expect: ok
  - name: allocation scans the free list, not every block (a fraction of the implicit-list cost)
    run: |
      got=$(cy-count /home/learner/lab/project-allocator/alloc)
      case "$got" in
        ''|*[!0-9]*) echo "no instruction count: $got" ;;
        *) awk -v b=45499597 -v g="$got" 'BEGIN { print (g * 5 < b) ? "ok" : "too slow" }' ;;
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

  /* Stage 4: an explicit free list. Free blocks are threaded onto a doubly linked list whose links
   * live in the payload the block is not using while free. Allocation now scans only free blocks,
   * not every block in the heap, so a heap full of live allocations no longer slows a request down. */

  #define ALIGN 16u
  #define HDR   16u
  #define FTR   8u
  #define INUSE 1u
  #define MIN   48u                 /* header + two link pointers + footer, rounded to 16 */
  #define CHUNK (64u * 1024u)
  #define RESERVE ((size_t)256 * 1024 * 1024)

  static unsigned char *heap_base, *heap_end, *heap_cap;
  static unsigned char *freep;      /* head of the free list */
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

  static void list_insert(unsigned char *b) {
      *lprev(b) = NULL;
      *lnext(b) = freep;
      if (freep) *lprev(freep) = b;
      freep = b;
  }
  static void list_remove(unsigned char *b) {
      unsigned char *p = *lprev(b), *n = *lnext(b);
      if (p) *lnext(p) = n; else freep = n;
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
      for (unsigned char *b = freep; b; b = *lnext(b))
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
A free block must be big enough to hold its own links. Set the minimum block size too small, on
line 15 of the finished `alloc.c`, and a free block's links and its footer share bytes:

```c
#define MIN   32u   /* too small: a header, a footer and two 8-byte links need 48 */
```

A 32-byte free block has its header in bytes 0 to 15, the `next` link in bytes 16 to 23, and the
`prev` link in bytes 24 to 31, which is exactly where its footer lives. `main.c` never makes a
block that small, so it still runs. The task's tests do, when splitting leaves a 32-byte
remainder, and the second check, run by `cy-test` under the sanitizers, fails with:

```console
alloc.c:81:24: runtime error: pointer index expression with base 0xfbff6f000830 overflowed to 0xffffffffffffd0b0
```

Line 81 is `unsigned char *prev = b - psize;` in `coalesce`. `list_insert` had stored a pointer in
the small block's last 8 bytes, over its footer, and the next backward merge read that pointer as
the block's size. Subtracting a heap address from `b` wrapped past zero, and UBSan stops on the
overflowing pointer arithmetic before anything reads through it. `MIN` must leave room for a
header, both link pointers and a footer, rounded up to the alignment, `16 + 16 + 8 = 40`, rounded
to `48`. The links live in the payload only because the payload is guaranteed large enough to
hold them.
````
