---
id: alignment-and-sizing
title: Aligned and sized allocation
summary: Ask for memory on a chosen alignment boundary with aligned_alloc, and release it with C23's free_sized and free_aligned_sized by telling free what you asked for.
minutes: 15
objectives:
  - Read a type's alignment with alignof and say why alignment matters
  - Allocate on a boundary with aligned_alloc and respect its rules
  - Release a block with C23 free_sized and free_aligned_sized
sources:
  - title: "cppreference: aligned_alloc"
    url: https://en.cppreference.com/w/c/memory/aligned_alloc
  - title: "cppreference: free_sized and free_aligned_sized"
    url: https://en.cppreference.com/w/c/memory/free_sized
  - title: "C23 working draft N3220 (7.24.3, memory management)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "posix_memalign(3) manual page"
    url: https://man7.org/linux/man-pages/man3/posix_memalign.3.html
    kind: reference
    note: The POSIX cousin of aligned_alloc, with the alignment rules spelled out.
---

Every object in C sits at an address that is a multiple of its *alignment*, a small
power of two that the hardware prefers or requires for that type. `malloc` already returns
memory aligned well enough for any ordinary object, so you rarely think about it. But a
cache line, a SIMD vector, a DMA buffer or a page each wants a stronger alignment than the
default. C11 added a way to ask for one, and C23 adds a pair of functions that free a
block with the size you asked for. This lesson covers that corner of the allocator.

## Alignment, read with alignof

`alignof(T)` gives the alignment `T` requires, in bytes. An object of type `T` may start
only at an address that is a multiple of `alignof(T)`:

```c
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>

int main(void) {
    printf("alignof(int)=%zu alignof(double)=%zu alignof(max_align_t)=%zu\n",
           alignof(int), alignof(double), alignof(max_align_t));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
alignof(int)=4 alignof(double)=8 alignof(max_align_t)=16
```

An `int` wants a 4-byte boundary and a `double` an 8-byte one. `max_align_t` is the type
with the largest alignment any ordinary type needs, 16 bytes on 64-bit Linux. That number
is the promise `malloc` makes for any block big enough to hold a `max_align_t`, and glibc
keeps it for every block, so you can store any ordinary type in it without asking for
more. You ask for stronger alignment only when a specific use needs it, such as a 64-byte
cache line or a 4096-byte page.

## aligned_alloc asks for a boundary

`aligned_alloc(alignment, size)` returns `size` bytes beginning on an `alignment`-byte
boundary, where `alignment` is a power of two the implementation supports. You free it
like any other block:

```c
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>

int main(void) {
    void *p = aligned_alloc(64, 128);     // 128 bytes, 64-byte aligned
    if (p == nullptr) return 1;
    printf("addr %% 64 == %zu\n", (size_t)p % 64);
    free(p);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
addr % 64 == 0
```

The address divides evenly by 64, which plain `malloc` would give you only by luck. The
alignment must be a power of two the implementation supports, or the call returns
`nullptr`. C11 also required `size` to be a multiple of `alignment`. C17 dropped that
rule, and glibc accepts any size, but rounding the size up to a multiple of the alignment
is still the portable habit. The result is checked for null exactly as `malloc`'s is.

## C23: telling free the size

Freeing is normally `free(p)`, and the allocator looks up the block's size itself. C23
adds two functions where you supply the size you originally asked for, so an allocator can
skip that lookup and tools can check the number:

- `free_sized(p, size)` frees a block you got from `malloc`, `calloc` or `realloc`, with
  the size you requested.
- `free_aligned_sized(p, alignment, size)` frees a block you got from `aligned_alloc`,
  with the same alignment and size.

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int *buf = malloc(8 * sizeof *buf);
    if (buf == nullptr) return 1;
    for (int i = 0; i < 8; i++) buf[i] = i;
    printf("%d %d\n", buf[0], buf[7]);
    free_sized(buf, 8 * sizeof *buf);       // the size we asked malloc for

    void *page = aligned_alloc(4096, 4096);
    if (page == nullptr) return 1;
    free_aligned_sized(page, 4096, 4096);   // the alignment and size we asked for
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
0 7
```

The size and alignment you pass must match what you requested, or the behaviour is
undefined, so these functions pay off only where the size is already in hand, such as a
struct that records its own capacity. Plain `free` stays correct for every block, and the
sized forms are an optimization and a check, not a replacement. Each sized form also
belongs to one family of allocations. A block from `aligned_alloc` goes to `free` or
`free_aligned_sized`, never to `free_sized`, and a block from `malloc` goes to `free` or
`free_sized`, never to `free_aligned_sized`. glibc's `<stdlib.h>` spells out the same
pairing in its comments.

## Check yourself

```quiz
id: malloc-alignment
question: What alignment does glibc's `malloc` give every block it returns?
options:
  - text: Enough for any ordinary type, that is `alignof(max_align_t)`.
    correct: true
    why: "`malloc` aligns for the strictest ordinary type, so any object fits, and on 64-bit Linux that is 16 bytes."
  - text: Exactly 8 bytes on every platform.
    why: It is `alignof(max_align_t)`, which is 16 on 64-bit Linux, not a fixed 8.
  - text: Only 1 byte, so you must align it yourself.
    why: "`malloc` already aligns for every ordinary type, and you ask for more only in special cases."
  - text: Whatever alignment you pass as a second argument.
    why: "`malloc` takes only a size. `aligned_alloc` is the one that takes an alignment."
explain: "`malloc` returns memory aligned for `max_align_t`, so any ordinary object may be stored in it. Stronger alignment needs `aligned_alloc`."
```

```quiz
id: trace-aligned-alloc
question: "What does `aligned_alloc(3, 12)` return, where 3 is the requested alignment?"
options:
  - text: "`nullptr`, because 3 is not a power of two."
    correct: true
    why: The alignment must be a supported power of two, and 3 is not, so the call fails and returns null.
  - text: A pointer aligned to 3 bytes.
    why: Alignment must be a power of two, so 3 cannot be requested.
  - text: A pointer aligned to 4, the next power of two.
    why: The call does not round the alignment up. It rejects a non-power-of-two and returns null.
  - text: It fails to compile.
    why: It compiles, though Clang warns that 3 is not a power of two. The failure comes at run time, as a null return with errno set to EINVAL.
explain: "`aligned_alloc` requires a power-of-two alignment the implementation supports, so `aligned_alloc(3, 12)` returns `nullptr`."
```

```quiz
id: which-free
question: You allocated `p` with `aligned_alloc(64, 256)`. Which call must you not use to release it?
options:
  - text: "`free_sized(p, 256)`"
    correct: true
    why: "`free_sized` is only for blocks from `malloc`, `calloc` or `realloc`. An `aligned_alloc` block goes to `free` or `free_aligned_sized`."
  - text: "`free(p)`"
    why: Plain `free` releases any allocated block, aligned or not.
  - text: "`free_aligned_sized(p, 64, 256)`"
    why: That matches the aligned allocation exactly and is correct.
  - text: None of them, because all three accept any block.
    why: Each sized form belongs to one family of allocations, and `free_sized` does not cover `aligned_alloc`.
explain: "An `aligned_alloc` block goes to `free` or `free_aligned_sized`, and a `malloc` block goes to `free` or `free_sized`. Crossing the pairs is undefined."
```

## Build it yourself

```task
id: page-aligned-block
title: Allocate on a page boundary
goal: |
  In `~/lab/memory-and-lifetimes/align`, `page_block()` in `block.c` should return a
  4096-byte block aligned to a 4096-byte page, but it uses plain `malloc`, which promises
  only `max_align_t` alignment, so the block is not page-aligned. Rewrite `page_block`
  to use `aligned_alloc` so the program prints exactly:

  ```
  aligned to 4096: yes
  ```
hints:
  - "`malloc` aligns only for `max_align_t`, 16 bytes here, not for a 4096-byte page."
  - "`aligned_alloc(4096, 4096)` returns a block on a 4096-byte boundary."
folder: /home/learner/lab/memory-and-lifetimes/align
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/align
  cd /home/learner/lab/memory-and-lifetimes/align
  [ -f block.h ] || cat > block.h <<'H'
  #include <stddef.h>
  void *page_block(void);
  int is_aligned(const void *p, size_t a);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include <stdlib.h>
  #include "block.h"
  int main(void) {
      void *p = page_block();
      if (p == nullptr) return 1;
      printf("aligned to 4096: %s\n", is_aligned(p, 4096) ? "yes" : "no");
      free_sized(p, 4096);
      return 0;
  }
  M
  [ -f block.c ] || cat > block.c <<'C'
  #include <stdlib.h>
  #include <stdint.h>
  #include "block.h"

  void *page_block(void) {
      return malloc(4096);   /* TODO: not page-aligned */
  }

  int is_aligned(const void *p, size_t a) {
      return (uintptr_t)p % a == 0;
  }
  C
checks:
  - name: the block is page-aligned
    run: cy-run /home/learner/lab/memory-and-lifetimes/align
    expect: "aligned to 4096: yes"
  - name: the returned pointer meets the alignment
    run: |
      cy-test /home/learner/lab/memory-and-lifetimes/align <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include "block.h"
      CY_TEST(aligned) {
          void *p = page_block();
          CY_ASSERT(p != nullptr);
          CY_ASSERT(is_aligned(p, 4096));
          free(p);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-lifetimes/align
  cat > block.c <<'C'
  #include <stdlib.h>
  #include <stdint.h>
  #include "block.h"

  void *page_block(void) {
      return aligned_alloc(4096, 4096);
  }

  int is_aligned(const void *p, size_t a) {
      return (uintptr_t)p % a == 0;
  }
  C
  cy-build .
```

````mistakes
A bad alignment ends in a null return, not a crash, so an unchecked result is where the
trouble starts. Here is a non-power-of-two alignment:

```c
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
    errno = 0;
    void *p = aligned_alloc(3, 12);
    printf("align 3: %s (%s)\n", p ? "ok" : "NULL", strerror(errno));
    free(p);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
align 3: NULL (Invalid argument)
```

GCC compiles it without a word. `aligned_alloc(3, 12)` returned null and set `errno` to
`EINVAL`, because 3 is not a power of two. The same happens for an alignment the
implementation does not support. Clang spots the constant at compile time:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:8:29: warning: requested alignment is not a power of 2 [-Wnon-power-of-two-alignment]
    8 |     void *p = aligned_alloc(3, 12);
      |                             ^
1 warning generated.
```

Neither compiler can check an alignment computed at run time. Treat `aligned_alloc` like
`malloc`, check the pointer against `nullptr` before you touch it, and keep the alignment
a power of two with the size rounded up to a multiple of it.
````
