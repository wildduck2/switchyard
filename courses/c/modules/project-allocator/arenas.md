---
id: arenas
title: "Per-thread arenas"
summary: "Give each thread its own arena, a complete heap with its own lock, so threads allocating at the same time rarely wait on each other instead of queueing through one global lock."
minutes: 18
objectives:
  - Make the allocator thread-safe with a lock around each arena
  - Assign each thread an arena so independent threads do not contend
  - Free a block back to the arena whose region owns its address
sources:
  - title: "man 3 pthread_mutex_lock"
    url: https://man7.org/linux/man-pages/man3/pthread_mutex_lock.3p.html
  - title: "Doug Lea, A Memory Allocator (arenas)"
    url: https://gee.cs.oswego.edu/dl/html/malloc.html
  - title: "The Linux Programming Interface: threads"
    url: https://man7.org/tlpi/
resources:
  - title: "glibc malloc internals: arenas"
    url: https://sourceware.org/glibc/wiki/MallocInternals
    kind: article
    note: How glibc gives threads separate arenas for exactly the reason this lesson does.
---

Everything so far assumed one thread. The moment two threads call `my_malloc` at the same time they
race on the free lists, and the only safe fix with a single heap is one global lock that every
allocation queues through, which turns a multicore machine back into a single core for allocation.
Real allocators avoid the queue by splitting the heap into *arenas*, several independent heaps,
each with its own lock, so two threads on different arenas never wait on each other.

## An arena is a whole heap

An arena bundles everything the single-threaded allocator kept in globals, plus a lock. In
`alloc.c`:

```c
typedef struct {
    unsigned char  *base, *end, *cap;
    unsigned char  *bins[CLASSES];
    size_t          managed, freeb;
    pthread_mutex_t lock;
} arena_t;

static arena_t arenas[NARENAS];
```

Each arena reserves its own region the first time it is used, keeps its own segregated free lists,
and is guarded by its own `pthread_mutex_t`. Every helper, `small_malloc`, `coalesce`, `take`, the
bin operations, now takes an `arena_t *` and touches only that arena's state, so an operation holds
one arena's lock and leaves the others free.

## One arena per thread

A thread is assigned an arena once, the first time it allocates, and remembers it in a
*thread-local* variable, a variable with a separate copy per thread. Assignment is round robin,
guarded by a small lock so two starting threads do not grab the same slot in a race. The
finished function reads:

```c
static thread_local arena_t *cur;

static arena_t *current_arena(void) {
    if (!cur) {
        pthread_mutex_lock(&assign_lock);
        cur = &arenas[assign_next++ % NARENAS];
        pthread_mutex_unlock(&assign_lock);
    }
    return cur;
}
```

`my_malloc` then locks the thread's own arena, allocates, and unlocks. Freeing is the subtle part.
A block must go back to the arena it came from, which is not necessarily the freeing thread's
arena, because one thread can free what another allocated. The owner is found by address, since
each arena's region is a distinct range:

```c
static arena_t *owner(unsigned char *b) {
    for (int i = 0; i < NARENAS; i++)
        if (arenas[i].base && b >= arenas[i].base && b < arenas[i].cap) return &arenas[i];
    return NULL;   /* outside every arena: a big mmap block */
}
```

The folder's `main.c` runs four threads, each allocating and freeing, and reports how many arenas
they spread across. The folder's `cflags` file holds `-pthread`, so the graders build it with
thread support:

```c
#include <pthread.h>
#include <stdio.h>
#include "alloc.h"
#define T 4
static void *work(void *arg) {
    (void)arg;
    for (int i = 0; i < 100; i++) my_free(my_malloc(64));
    return NULL;
}
int main(void) {
    pthread_t th[T];
    for (int i = 0; i < T; i++) pthread_create(&th[i], NULL, work, NULL);
    for (int i = 0; i < T; i++) pthread_join(th[i], NULL);
    printf("%d threads ran across %d arenas\n", T, my_arenas_used());
    return 0;
}
```

With the task below finished:

```console
$ cy-run /home/learner/lab/project-allocator/alloc
4 threads ran across 4 arenas
```

Four threads, four arenas, four locks, so no two of them queue through the same one. A big mmap
block belongs to no arena, so `owner` returns null and `free` unmaps it, exactly as before.

```quiz
id: why-arenas
question: What problem do per-thread arenas solve that a single global lock does not?
options:
  - text: Threads allocating at the same time contend on one lock and serialize, while separate arenas with separate locks keep independent threads running in parallel.
    correct: true
    why: One lock makes allocation a bottleneck under concurrency, and per-arena locks remove the contention between threads on different arenas.
  - text: A global lock cannot make the allocator correct, only arenas can.
    why: A global lock is correct. It is slow under contention, which is what arenas fix.
  - text: Arenas remove the need for any locking at all.
    why: Each arena still has a lock, and the gain is that threads rarely want the same one.
  - text: Arenas mean a thread can allocate without a system call.
    why: System calls were already rare, and arenas address lock contention, not syscalls.
explain: A single lock forces every thread's allocation through one queue. Giving each thread its own arena and lock means threads on different arenas never wait on each other, so allocation scales with cores.
```

```quiz
id: free-to-owner
question: "A block was allocated by thread A (on arena 1) and is freed by thread B (on arena 2). Which arena must the block return to, and how is it found?"
options:
  - text: Arena 1, found by testing which arena's address range contains the block.
    correct: true
    why: A block belongs to the arena whose region it was carved from, and its address identifies that arena regardless of which thread frees it.
  - text: Arena 2, because the freeing thread owns the block now.
    why: The block's metadata and neighbours live in arena 1, and returning it to arena 2 would corrupt both.
  - text: Either arena, because free lists are shared across arenas.
    why: Each arena has its own free lists, and a block must go back to its own, found by address.
  - text: Neither, because the block is unmapped.
    why: Only big mmap blocks are unmapped, and a small block returns to its owning arena.
explain: A block's header, footer and neighbours live in the arena it was allocated from. Freeing it elsewhere would corrupt that arena's structure, so `owner` finds the arena by address and the block returns there.
```

## Build the arenas

```task
id: implement-arenas
title: Give each thread its own arena
goal: |
  In `~/lab/project-allocator/alloc`, the allocator is arena-based and thread-safe, but
  `current_arena` hands every thread `arenas[0]`, so all threads share one arena and one lock.
  Rewrite `current_arena` to assign each thread a different arena the first time it allocates. Under
  `assign_lock`, set the thread-local `cur` to `&arenas[assign_next++ % NARENAS]`, and return it.
hints:
  - "`cur` is `thread_local`, so each thread has its own, and you set it once, when it is still null."
  - "Hold `assign_lock` only around `assign_next++` so two threads cannot pick the same slot."
  - "Round robin with `assign_next % NARENAS` spreads threads across the arenas."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/arenas.sh
  prepare_arenas
checks:
  - name: the library builds clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: threads spread across arenas and never corrupt each other
    run: |
      cy-test /home/learner/lab/project-allocator/alloc <<'T'
      #include <cy/assert.h>
      #include <pthread.h>
      #include <stdint.h>
      #include <string.h>
      #include "alloc.h"
      static volatile int bad = 0;
      static void *worker(void *arg) {
          int id = (int)(intptr_t)arg;
          enum { N = 150 }; void *p[N]; size_t sz[N];
          unsigned r = (unsigned)id * 2654435761u + 1;
          for (int i = 0; i < N; i++) {
              r = r * 1103515245u + 12345u; size_t s = (r >> 5) % 2000 + 1;
              p[i] = my_malloc(s);
              if (!p[i] || (uintptr_t)p[i] % 16) { bad = 1; return NULL; }
              sz[i] = s; memset(p[i], (id * 7 + i) & 0xff, s);
          }
          for (int i = 0; i < N; i++) { unsigned char *q = p[i]; for (size_t k = 0; k < sz[i]; k++) if (q[k] != (unsigned char)((id * 7 + i) & 0xff)) bad = 1; }
          for (int i = 0; i < N; i++) my_free(p[i]);
          return NULL;
      }
      CY_TEST(threads_use_several_arenas) {
          enum { T = 8 }; pthread_t th[T];
          for (int i = 0; i < T; i++) CY_ASSERT_EQ(pthread_create(&th[i], NULL, worker, (void *)(intptr_t)i), 0);
          for (int i = 0; i < T; i++) pthread_join(th[i], NULL);
          CY_ASSERT_EQ(bad, 0);
          CY_ASSERT(my_arenas_used() >= 2);     /* threads really did spread out */
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-allocator/alloc
  cat > alloc.c <<'C'
  #define _DEFAULT_SOURCE
  #include <pthread.h>
  #include <stdint.h>
  #include <string.h>
  #include <sys/mman.h>
  #include "alloc.h"

  /* Stage 8: per-thread arenas. A single global lock would serialise every thread through one
   * allocator. Instead there are several arenas, each a complete heap with its own free lists and
   * its own lock, and each thread is assigned one. Two threads on different arenas never wait on
   * each other. A block is freed back to the arena whose region contains its address. */

  #define ALIGN 16u
  #define HDR   16u
  #define FTR   8u
  #define INUSE 1u
  #define MIN   48u
  #define CHUNK (64u * 1024u)
  #define RESERVE ((size_t)64 * 1024 * 1024)   /* per arena */
  #define BIG   (128u * 1024u)
  #define CLASSES 12
  #define NARENAS 4

  typedef struct {
      unsigned char  *base, *end, *cap;
      unsigned char  *bins[CLASSES];
      size_t          managed, freeb;
      pthread_mutex_t lock;
  } arena_t;

  static arena_t arenas[NARENAS] = {
      { .lock = PTHREAD_MUTEX_INITIALIZER }, { .lock = PTHREAD_MUTEX_INITIALIZER },
      { .lock = PTHREAD_MUTEX_INITIALIZER }, { .lock = PTHREAD_MUTEX_INITIALIZER },
  };
  static pthread_mutex_t assign_lock = PTHREAD_MUTEX_INITIALIZER;
  static pthread_mutex_t big_lock = PTHREAD_MUTEX_INITIALIZER;
  static unsigned assign_next;
  static size_t mmap_total;
  static thread_local arena_t *cur;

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
  static void bin_insert(arena_t *a, unsigned char *b) {
      int c = size_class(bsize(b));
      *lprev(b) = NULL;
      *lnext(b) = a->bins[c];
      if (a->bins[c]) *lprev(a->bins[c]) = b;
      a->bins[c] = b;
  }
  static void bin_remove(arena_t *a, unsigned char *b) {
      int c = size_class(bsize(b));
      unsigned char *p = *lprev(b), *n = *lnext(b);
      if (p) *lnext(p) = n; else a->bins[c] = n;
      if (n) *lprev(n) = p;
  }

  static int arena_start(arena_t *a) {
      if (a->base) return 1;
      void *r = mmap(NULL, RESERVE, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
      if (r == MAP_FAILED) return 0;
      a->base = a->end = r;
      a->cap = a->base + RESERVE;
      return 1;
  }
  static unsigned char *heap_extend(arena_t *a, size_t need) {
      size_t grow = roundup(need < CHUNK ? CHUNK : need, ALIGN);
      if (a->end + grow > a->cap) return NULL;
      unsigned char *b = a->end;
      a->end += grow;
      a->managed += grow;
      a->freeb += grow;
      bset(b, grow, 0);
      return b;
  }
  static unsigned char *coalesce(arena_t *a, unsigned char *b) {
      size_t size = bsize(b);
      unsigned char *after = b + size;
      if (after < a->end && !inuse(after)) {
          bin_remove(a, after);
          size += bsize(after);
          bset(b, size, 0);
      }
      if (b > a->base) {
          size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
          unsigned char *prev = b - psize;
          if (!inuse(prev)) {
              bin_remove(a, prev);
              size += psize;
              b = prev;
              bset(b, size, 0);
          }
      }
      return b;
  }
  static void *take(arena_t *a, unsigned char *b, size_t need) {
      size_t size = bsize(b);
      a->freeb -= size;
      if (size - need >= MIN) {
          unsigned char *rest = b + need;
          bset(rest, size - need, 0);
          bin_insert(a, rest);
          a->freeb += size - need;
          bset(b, need, 1);
      } else {
          bset(b, size, 1);
      }
      return payload(b);
  }
  static void *small_malloc(arena_t *a, size_t need) {
      for (int c = size_class(need); c < CLASSES; c++)
          for (unsigned char *b = a->bins[c]; b; b = *lnext(b))
              if (bsize(b) >= need) { bin_remove(a, b); return take(a, b, need); }
      unsigned char *b = heap_extend(a, need);
      if (!b) return NULL;
      b = coalesce(a, b);
      return take(a, b, need);
  }

  static arena_t *current_arena(void) {
      if (!cur) {
          pthread_mutex_lock(&assign_lock);
          cur = &arenas[assign_next++ % NARENAS];
          pthread_mutex_unlock(&assign_lock);
      }
      return cur;
  }
  static arena_t *owner(unsigned char *b) {
      for (int i = 0; i < NARENAS; i++)
          if (arenas[i].base && b >= arenas[i].base && b < arenas[i].cap) return &arenas[i];
      return NULL;
  }

  static void *big_malloc(size_t size) {
      size_t total = roundup(size + HDR, 4096);
      void *r = mmap(NULL, total, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
      if (r == MAP_FAILED) return NULL;
      *(size_t *)r = total | INUSE;
      pthread_mutex_lock(&big_lock);
      mmap_total += total;
      pthread_mutex_unlock(&big_lock);
      return (unsigned char *)r + HDR;
  }

  void *my_malloc(size_t size) {
      if (size == 0) return NULL;
      if (size >= BIG) return big_malloc(size);
      size_t need = roundup(size + HDR + FTR, ALIGN);
      if (need < MIN) need = MIN;
      arena_t *a = current_arena();
      pthread_mutex_lock(&a->lock);
      if (!arena_start(a)) { pthread_mutex_unlock(&a->lock); return NULL; }
      void *p = small_malloc(a, need);
      pthread_mutex_unlock(&a->lock);
      return p;
  }

  void my_free(void *ptr) {
      if (!ptr) return;
      unsigned char *b = from_payload(ptr);
      arena_t *a = owner(b);
      if (!a) {
          size_t total = *(size_t *)b & ~(size_t)(ALIGN - 1);
          pthread_mutex_lock(&big_lock);
          mmap_total -= total;
          pthread_mutex_unlock(&big_lock);
          munmap(b, total);
          return;
      }
      pthread_mutex_lock(&a->lock);
      size_t size = bsize(b);
      bset(b, size, 0);
      a->freeb += size;
      b = coalesce(a, b);
      bin_insert(a, b);
      pthread_mutex_unlock(&a->lock);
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
      arena_t *a = owner(b);
      if (!a) {   /* big block: copy to a fresh allocation */
          void *np = my_malloc(size);
          if (!np) return NULL;
          size_t old = (*(size_t *)b & ~(size_t)(ALIGN - 1)) - HDR;
          memcpy(np, ptr, old < size ? old : size);
          my_free(ptr);
          return np;
      }
      size_t need = roundup(size + HDR + FTR, ALIGN);
      if (need < MIN) need = MIN;
      pthread_mutex_lock(&a->lock);
      size_t have = bsize(b);
      if (have >= need) { pthread_mutex_unlock(&a->lock); return ptr; }
      unsigned char *after = b + have;
      if (after < a->end && !inuse(after) && have + bsize(after) >= need) {
          bin_remove(a, after);
          a->freeb -= bsize(after);
          size_t merged = have + bsize(after);
          if (merged - need >= MIN) {
              unsigned char *rest = b + need;
              bset(rest, merged - need, 0);
              bin_insert(a, rest);
              a->freeb += merged - need;
              bset(b, need, 1);
          } else {
              bset(b, merged, 1);
          }
          pthread_mutex_unlock(&a->lock);
          return ptr;
      }
      pthread_mutex_unlock(&a->lock);
      void *np = my_malloc(size);
      if (!np) return NULL;
      size_t old = have - HDR - FTR;
      memcpy(np, ptr, old < size ? old : size);
      my_free(ptr);
      return np;
  }

  size_t my_heap_bytes(void) {
      size_t t = 0;
      for (int i = 0; i < NARENAS; i++) t += arenas[i].managed;
      return t;
  }
  size_t my_free_bytes(void) {
      size_t t = 0;
      for (int i = 0; i < NARENAS; i++) t += arenas[i].freeb;
      return t;
  }

  int my_arenas_used(void) {
      int n = 0;
      for (int i = 0; i < NARENAS; i++) if (arenas[i].managed > 0) n++;
      return n;
  }
  C
  cy-build .
```

````mistakes
An arena's lock is not decoration. Drop it and the free lists corrupt under concurrency. This is
`my_malloc` from the finished `alloc.c`, with the lock and unlock taken out:

```c
arena_t *a = current_arena();
if (!arena_start(a)) return NULL;
return small_malloc(a, need);   /* no lock: two threads splice the same list at once */
```

The task's second check runs eight threads, so two share each of the four arenas, and each thread
fills its blocks with a byte pattern of its own. The race needs two threads inside the same list
at the same instant, so the check does not fail every time. It passed 10 runs out of 15, and the
5 failures stopped in three different places. Two of them:

```console
alloc.c:70:22: runtime error: store to misaligned address 0x8484848484848494 for type 'unsigned char *', which requires 8 byte alignment
```

```console
alloc.c:43:48: runtime error: load of misaligned address 0x9393939393939393 for type 'size_t', which requires 8 byte alignment
```

The addresses give the race away. `0x8484848484848494` is almost all `0x84` bytes, and
`0x9393939393939393` is nothing but `0x93`, the fill patterns of two of the threads. One thread
took a block off a list while another was still unlinking it, and the block's new owner filled it
with data. The other thread then read a link out of that payload, got pattern bytes back as a
pointer, and used it. In the first run line 70, `*lprev(n) = p` in `bin_remove`, stored through
it, and in the second `bsize` on line 43 read a size through it. A check that fails only some of the time is how a data race looks from the
outside, and a passing run proves nothing.

Per-thread arenas reduce how often two threads want the same lock, but they do not remove the lock.
Every touch of an arena's free lists, in `my_malloc` and in `my_free`, must hold that arena's
lock.
````
