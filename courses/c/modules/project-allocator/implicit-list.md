---
id: implicit-list
title: "An implicit free list"
summary: "Put a header on every block so the allocator knows each block's size and whether it is free, walk the blocks end to end, and allocate first fit so a freed block is reused."
minutes: 18
objectives:
  - Give every block a header holding its size and an in-use bit
  - Walk the heap as an implicit list by stepping from one header to the next
  - Allocate first fit and reuse a freed block instead of always growing
sources:
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: malloc"
    url: https://en.cppreference.com/w/c/memory/malloc
  - title: "Effective C, 2nd edition: Dynamically Allocated Memory"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "CS:APP, Dynamic Memory Allocation (chapter 9.9)"
    url: https://csapp.cs.cmu.edu/
    kind: book
    note: The implicit-list allocator this lesson follows, with the same header and first-fit search.
---

The bump allocator could not free a block because it kept no record of where blocks were. The fix
is the idea the rest of the allocator is built on. Put a small *header* in front of every block
that says how big the block is and whether it is in use. With that, the heap stops being an opaque
run of bytes and becomes a list you can walk, one block to the next, which is why this layout is
called an *implicit free list*. The links are not pointers. They are the sizes.

## A header on every block

Each block starts with a `size_t` header. The block's total size is always a multiple of 16, so
its low four bits are always zero, and the allocator takes the lowest bit to mean "in use". One
word carries both facts:

```text
block of total size S (a multiple of 16), payload starts 16 bytes in

 0           8              16                         S
 | header    | (padding)    | payload ...             |
 | S | used  |              | what the caller gets     |
```

The header is reserved as 16 bytes so the payload that follows is 16-aligned, the strictest
alignment any C type needs here. Reading the fields is a mask and a test, and writing them sets
the size with the bit folded in. These three helpers are in `alloc.c`:

```c
static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
static void   bset(unsigned char *b, size_t size, int used) {
    *(size_t *)b = size | (used ? INUSE : 0);
}
```

Masking off the low bits in `bsize` is not optional. The size and the flag share one word, and
code that reads the word as a size without clearing the flag gets a number one larger than the
real size, which is where this lesson's Mistakes box ends up.

## Walking the heap, first fit

Because every header holds a size, the block after `b` starts at `b + bsize(b)`. Walking from
`heap_base` to `heap_end` visits every block in order, and *first fit* takes the first free one
big enough. The finished search reads:

```c
static void *small_malloc(size_t need) {
    for (unsigned char *b = heap_base; b < heap_end; b += bsize(b))
        if (!inuse(b) && bsize(b) >= need) return take(b, need);
    unsigned char *b = heap_extend(need);     /* nothing fit: grow the heap */
    if (!b) return NULL;
    return take(b, need);
}
```

`take` marks the block in use and, if the block is much larger than needed, splits off the
remainder as a smaller free block so the extra bytes are not wasted. Freeing is now trivial.
Clear the in-use bit, and the block is available again. The folder's `main.c` allocates a block,
frees it, and allocates a smaller one, which first fit drops straight back into the freed block:

```c
#include <stdint.h>
#include <stdio.h>
#include "alloc.h"
int main(void) {
    void *a = my_malloc(100);
    my_free(a);
    void *b = my_malloc(80);                 /* first fit lands back in a's block */
    printf("reused a's block: %s\n", a == b ? "yes" : "no");
    printf("free bytes waiting: %zu of %zu\n", my_free_bytes(), my_heap_bytes());
    my_free(b);
    return 0;
}
```

With the task below finished, it reports:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
reused a's block: yes
free bytes waiting: 65440 of 65536
```

The second line is the other half of the header's payoff. Because every block's size is known,
the allocator can total the free blocks and report them, which is what `my_free_bytes` does and
what the measuring lesson will lean on. The heap grew by one 65536-byte chunk, and 65440 bytes of
it are free, everything except `b`'s 96-byte block, its 80 bytes of payload plus the 16-byte
header.

## What this still gets wrong

Walking every block means a request steps over allocated blocks too, so a heap with thousands of
live blocks makes every allocation slow, and the explicit-list lesson fixes that. And two freed
blocks side by side stay two blocks. Nothing merges them, so a later large request may not fit even
though the free bytes are there. Coalescing is the next lesson.

```quiz
id: implicit-link
question: In an implicit free list, how does the allocator get from one block to the next?
options:
  - text: It adds the current block's size to its address, because each header stores the block's total size.
    correct: true
    why: The links are implicit. `b + bsize(b)` is the next header, so the sizes thread the blocks together.
  - text: It follows a next pointer stored in each block's header.
    why: That is an explicit free list, a later lesson, and an implicit list has no pointers, only sizes.
  - text: It scans forward byte by byte looking for the next header.
    why: No scanning is needed, because the size says exactly where the next block begins.
  - text: It keeps an array of every block's address.
    why: There is no such array, and the sizes themselves locate each successive block.
explain: An implicit list stores a size in every header, so the next block is always `b + bsize(b)`. Walking the heap is adding sizes, not following pointers.
```

```quiz
id: inuse-bit-mask
question: "The header stores `size | INUSE`. A function reads the size with `*(size_t *)b` and forgets to mask off the low bit. For an in-use block of true size 48, what size does it read, and what breaks?"
options:
  - text: It reads 49, so `b + 49` lands one byte into the block and every later header read is misaligned.
    correct: true
    why: The in-use bit adds 1, the walk steps to an odd address, and reading a `size_t` there is undefined and misaligned.
  - text: It reads 48, because the compiler masks the flag automatically.
    why: Nothing masks it for you, and the raw word is `48 | 1`, which is 49.
  - text: It reads 0, because the flag clears the size.
    why: The flag is ORed in beside the size, so the value is 49, not 0.
  - text: It reads 48 but marks the block free.
    why: The size is wrong, 49, and the walk, not the flag, is what breaks.
explain: The size and the in-use bit share a word. Reading it without `& ~(ALIGN - 1)` yields 49, so stepping by it desyncs the walk and the next header read is misaligned, which UBSan reports.
```

## Build the search

```task
id: implement-first-fit
title: Walk the implicit list and allocate first fit
goal: |
  In `~/lab/project-allocator/alloc`, the headers, `take`, `heap_extend` and `my_free` are
  written, but `small_malloc` is a placeholder that always grows the heap and never reuses a freed
  block. Rewrite it to walk the implicit list from `heap_base`, stepping `b += bsize(b)`, and hand
  out the first block with `!inuse(b)` and `bsize(b) >= need` using `take`. If none fits, fall back
  to growing the heap as the current code does.
hints:
  - "Step with `b += bsize(b)`, and stop at `heap_end`."
  - "`take(b, need)` marks the block used and splits off any large remainder, so return what it gives you."
  - "Reuse is what this lesson adds. After a `my_free`, the next fitting request should land in that block."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/implicit.sh
  prepare_implicit
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: a freed block is reused, blocks stay distinct and aligned
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include <stdint.h>
      #include <string.h>
      #include "alloc.h"
      CY_TEST(first_fit_reuses) {
          void *a = my_malloc(100);
          my_free(a);
          void *b = my_malloc(80);
          CY_ASSERT(a == b);                 /* first fit dropped back into a's block */
      }
      CY_TEST(distinct_and_aligned) {
          void *p[64];
          for (int i = 0; i < 64; i++) {
              p[i] = my_malloc((size_t)i * 3 + 1);
              CY_ASSERT(p[i] && (uintptr_t)p[i] % 16 == 0);
              memset(p[i], i, (size_t)i * 3 + 1);
          }
          for (int i = 0; i < 64; i++) {
              unsigned char *q = p[i];
              for (size_t k = 0; k < (size_t)i * 3 + 1; k++) CY_ASSERT_EQ(q[k], (unsigned char)i);
          }
          for (int i = 0; i < 64; i++) my_free(p[i]);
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

  /* Stage 2: an implicit free list. Every block begins with a header holding its total size and a
   * low bit that says whether it is in use. The blocks sit end to end across the heap, so the whole
   * list is walked by stepping from one header to the next. Allocation is first fit; freeing clears
   * the in-use bit so a later request can reuse the block. Freed neighbours do not yet merge. */

  #define ALIGN 16u
  #define HDR   16u                 /* reserved before the payload, to keep it 16-aligned */
  #define INUSE 1u
  #define MIN   32u                 /* a header plus at least one 16-byte payload slot */
  #define CHUNK (64u * 1024u)
  #define RESERVE ((size_t)256 * 1024 * 1024)

  static unsigned char *heap_base, *heap_end, *heap_cap;
  static size_t heap_managed, free_total;

  static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

  static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
  static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
  static void   bset(unsigned char *b, size_t size, int used) {
      *(size_t *)b = size | (used ? INUSE : 0);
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

  /* b is a free block; hand out `need` bytes and leave the rest as a smaller free block. */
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

  /* Walk the implicit list for the first free block large enough. */
  static void *small_malloc(size_t need) {
      for (unsigned char *b = heap_base; b < heap_end; b += bsize(b))
          if (!inuse(b) && bsize(b) >= need) return take(b, need);
      unsigned char *b = heap_extend(need);
      if (!b) return NULL;
      return take(b, need);
  }

  void *my_malloc(size_t size) {
      if (size == 0) return NULL;
      if (!heap_start()) return NULL;
      size_t need = roundup(size + HDR, ALIGN);
      if (need < MIN) need = MIN;
      return small_malloc(need);
  }

  void my_free(void *ptr) {
      if (!ptr) return;
      unsigned char *b = from_payload(ptr);
      size_t size = bsize(b);
      bset(b, size, 0);
      free_total += size;            /* no merging yet: the block is reusable on its own */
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
      size_t old = bsize(b) - HDR;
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
The one new bug this lesson invites is forgetting to mask the in-use bit out of a size. Change
line 24 of the finished `alloc.c` so `bsize` returns the raw header word, flag and all:

```c
static size_t bsize(unsigned char *b) { return *(size_t *)b; }   /* wrong: flag left in */
```

It compiles cleanly. Built with the sanitizers `cy-test` uses, `main.c` stops on its second
`my_malloc`:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined -fno-sanitize-recover=all -Wall -Wextra alloc.c main.c -o prog
$ ./prog
alloc.c:25:54: runtime error: load of misaligned address 0xfbffaac00081 for type 'size_t', which requires 8 byte alignment
0xfbffaac00081: note: pointer points here
 00 00 00  80 ff 00 00 00 00 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00 00 00 00  00 00 00 00 00
              ^
```

`my_free(a)` read `a`'s size as 129, the true 128 plus the in-use bit, and wrote 129 back as the
size of the freed block. 129 is odd, so its low bit still says "in use". The next walk took the
block for a live one, stepped past it by 129 bytes and landed one byte past a 16-byte boundary,
and the first read there, in `inuse` on line 25, loaded a `size_t` from an odd address. That load is undefined, and UBSan stops the program on it. The
note shows the bytes around the address, with the caret under the first byte of the load. On
this Arm machine the address starts `0xfbff`, and the exact value changes from run to run.

The fix is the mask: `*(size_t *)b & ~(size_t)(ALIGN - 1)`. Every place that reads a size from a
header or footer must clear the low bits first, because the size and the flags live in the same
word. This is the single most common bug in a tag-based allocator, and it will come back when the
footer arrives next lesson.
````
