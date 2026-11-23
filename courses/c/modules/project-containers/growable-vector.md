---
id: growable-vector
title: "A growable vector"
summary: "Build a dynamic array that stores fixed-size elements, grows by doubling so a push costs amortized constant time, and hands back element addresses without ever reading out of bounds."
minutes: 18
objectives:
  - Store elements of any fixed size in one block with memcpy and element arithmetic
  - Grow with realloc by doubling, for amortized constant-time push
  - Return element addresses safely and never read past the length
sources:
  - title: "cppreference: realloc"
    url: https://en.cppreference.com/w/c/memory/realloc
  - title: "Modern C, 3rd edition: Dynamic allocation"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: memcpy"
    url: https://en.cppreference.com/w/c/string/byte/memcpy
resources:
  - title: "Dynamic arrays and amortized analysis"
    url: https://en.wikipedia.org/wiki/Dynamic_array
    kind: article
    note: Where the doubling strategy and its amortized constant-time push come from.
---

The first container is the one every program reaches for, a *vector*, a growable array that
starts empty and makes room as you push into it. The hard part in C is that there is no
generic element type to lean on. A vector of packet lengths and a vector of 64-byte cache
lines store different-sized things, and the container must handle both without knowing what an
element is. The answer is to store bytes. The vector keeps one block, a count of elements, a
capacity, and the one number that makes it generic, the size of an element.

## Elements are bytes, addressed by stride

The `vec` from the header holds `data`, the block, along with `len`, `cap` and `elem_size`.
Element `i` lives at `data + i * elem_size`, so with `elem_size` known, the vector can copy an
element in or hand its address out without ever naming its type:

```text
elem_size = 4 (an int), len = 3, cap = 4

data -> [ 11 ][ 22 ][ 33 ][ ?? ]
          0     4     8    12     byte offset = i * elem_size
```

A push copies `elem_size` bytes from the caller's element into the next slot with `memcpy`,
then bumps `len`. `vec_at` returns the address `data + i * elem_size`, which the caller casts
back to the real type. Nothing in the vector knows whether those four bytes are an `int` or
the low half of a pointer, and that is exactly why one implementation serves every element
type.

## Growth by doubling

When `len` reaches `cap`, the block is full and the next push must enlarge it. The tool is
`realloc`, which resizes a block and copies the old bytes into the new one if it has to move.
The strategy that matters is how much to grow, and the answer is to double. This is the
`vec_grow` helper and the `vec_push` that calls it:

```c
static bool vec_grow(vec *v) {
    size_t ncap = v->cap ? v->cap * 2 : 4;
    unsigned char *nd = realloc(v->data, ncap * v->elem_size);
    if (!nd) return false;
    v->data = nd;
    v->cap = ncap;
    return true;
}

bool vec_push(vec *v, const void *elem) {
    if (v->len == v->cap && !vec_grow(v)) return false;
    memcpy(v->data + v->len * v->elem_size, elem, v->elem_size);
    v->len++;
    return true;
}
```

Doubling is not an arbitrary choice. If you grew by one element each time, pushing *n*
elements would copy roughly *n²/2* elements in total, because every push past the first may
re-copy everything. With doubling, the copies across the whole sequence add up to fewer than
*2n*, so the average cost of a push stays constant however large the vector grows. That
average over the sequence is what *amortized* means. This lesson's demo `main.c` pushes
seventeen integers and prints the capacity each time it changes:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    vec v = vec_new(sizeof(int));
    size_t prev = 0;
    printf("caps:");
    for (int i = 1; i <= 17; i++) {
        vec_push(&v, &i);
        if (v.cap != prev) { printf(" %zu", v.cap); prev = v.cap; }
    }
    printf("\nlen=%zu\n", vec_len(&v));
    int last = 0;
    vec_pop(&v, &last);
    printf("popped %d, len now %zu\n", last, vec_len(&v));
    vec_free(&v);
    return 0;
}
```

Once your `vec.c` works, the capacity climbs in powers of two:

```console
$ cy-run /home/learner/lab/project-containers/containers
caps: 4 8 16 32
len=17
popped 17, len now 16
```

Four pushes fit the first block, the fifth doubles it to 8, the ninth to 16 and the seventeenth
to 32. Seventeen pushes triggered four allocations, not seventeen. The pop then hands back the
last element, 17, and leaves 16.

## Reading without reading too far

`vec_at` is where a container is easy to get dangerously wrong. The honest version checks the
index against `len`, not `cap`, and refuses anything out of range:

```c
void *vec_at(const vec *v, size_t i) {
    if (i >= v->len) return nullptr;
    return v->data + i * v->elem_size;
}
```

The block may hold `cap` elements' worth of bytes, but only the first `len` of them have been
written. Returning an address at index `len` or beyond hands back a pointer into uninitialized
or unowned memory, and reading through it gives garbage at best and undefined behaviour past
the block. Bounding by `len` is the difference between a container and a trap.

```quiz
id: why-double
question: Why does the vector double its capacity when it grows, rather than adding a fixed number of elements each time?
options:
  - text: So the total copying across n pushes stays proportional to n, making each push amortized constant time.
    correct: true
    why: With doubling the copies over the whole sequence add up to less than 2n, while growing by a constant re-copies order-n elements each time, giving order-n-squared in total.
  - text: Because realloc only accepts power-of-two sizes.
    why: "`realloc` accepts any size, and doubling is a performance choice."
  - text: To guarantee the block never moves in memory.
    why: Doubling still reallocates and may move the block. It bounds the number of moves, not whether they happen.
  - text: Because a vector may hold at most twice its initial capacity.
    why: It can grow without limit, and doubling keeps the growth cost low.
explain: Doubling spreads the cost of copying over the whole sequence of pushes, so the average push is constant time even as the vector grows arbitrarily large.
```

```quiz
id: realloc-move-trace
question: "You hold `int *p = vec_at(&v, 0);` then push enough elements that the vector grows. What is now true of `p`?"
options:
  - text: "`p` may dangle, because `realloc` can move the block, leaving `p` pointing at the freed old one."
    correct: true
    why: A growth that moves the block frees the old memory, so any pointer saved into it beforehand is invalid afterward.
  - text: "`p` always still points at element 0, because element 0 never moves."
    why: If the block moves, element 0 moves with it, and the old address is freed.
  - text: "`p` is fine because `vec_at` returns a copy of the element."
    why: "`vec_at` returns the element's address, not a copy, and after a move that address is stale."
  - text: The push fails, so nothing changes.
    why: The push succeeds and may reallocate. It is the saved pointer that becomes invalid.
explain: "A saved element pointer is only valid until the next growth. After a `realloc` that moves the block, fetch the address again with `vec_at`, and do not keep one across a push."
```

## Build the vector

```task
id: implement-vec
title: Implement push, at and pop
goal: |
  In `~/lab/project-containers/containers`, `vec.c` has `vec_new`, `vec_len` and `vec_free`
  written, but `vec_push`, `vec_at` and `vec_pop` are stubs. Implement all three.

  - `vec_push` grows by doubling when `len == cap`, starting at 4, then copies the element in
    with `memcpy` and bumps `len`. It returns `false` only if a growth fails.
  - `vec_at` returns `data + i * elem_size` when `i < len`, otherwise `nullptr`.
  - `vec_pop`, if the vector is not empty, shrinks `len` by one and, when `out` is not
    `nullptr`, copies the removed element there. It returns whether anything was popped.

  The hidden tests push a hundred elements, read them back, check the out-of-range index, and
  run under the sanitizers and valgrind, so the block must be freed exactly once.
hints:
  - "Element `i` is at `v->data + i * v->elem_size`, so copy `v->elem_size` bytes with `memcpy`."
  - "Grow with `realloc(v->data, ncap * v->elem_size)` and only commit the new pointer and `cap` when it succeeds."
  - "`vec_pop` decrements `len` first, then copies from the new `len` offset."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/vec.sh
  prepare_vec
checks:
  - name: the library still builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: push grows, order holds, and out-of-range is refused
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include "containers.h"
      CY_TEST(order_and_growth) {
          vec v = vec_new(sizeof(int));
          for (int i = 0; i < 100; i++) CY_ASSERT(vec_push(&v, &i));
          CY_ASSERT_EQ(vec_len(&v), 100);
          for (int i = 0; i < 100; i++) CY_ASSERT_EQ(*(int *)vec_at(&v, (size_t)i), i);
          CY_ASSERT(vec_at(&v, 100) == nullptr);
          vec_free(&v);
      }
      CY_TEST(pop_order_and_empty) {
          vec v = vec_new(sizeof(long));
          for (long i = 0; i < 5; i++) vec_push(&v, &i);
          long out = -1;
          CY_ASSERT(vec_pop(&v, &out));
          CY_ASSERT_EQ(out, 4);
          CY_ASSERT_EQ(vec_len(&v), 4);
          vec v2 = vec_new(sizeof(long));
          CY_ASSERT(!vec_pop(&v2, nullptr));
          vec_free(&v);
          vec_free(&v2);
      }
      T
    expect: ok
  - name: no leaks across growth
    run: cy-mem /home/learner/lab/project-containers/containers
    expect: ok
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > vec.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "containers.h"

  vec vec_new(size_t elem_size) {
      return (vec){ .data = nullptr, .len = 0, .cap = 0, .elem_size = elem_size };
  }

  static bool vec_grow(vec *v) {
      size_t ncap = v->cap ? v->cap * 2 : 4;
      unsigned char *nd = realloc(v->data, ncap * v->elem_size);
      if (!nd) return false;
      v->data = nd;
      v->cap = ncap;
      return true;
  }

  bool vec_push(vec *v, const void *elem) {
      if (v->len == v->cap && !vec_grow(v)) return false;
      memcpy(v->data + v->len * v->elem_size, elem, v->elem_size);
      v->len++;
      return true;
  }

  void *vec_at(const vec *v, size_t i) {
      if (i >= v->len) return nullptr;
      return v->data + i * v->elem_size;
  }

  bool vec_pop(vec *v, void *out) {
      if (v->len == 0) return false;
      v->len--;
      if (out) memcpy(out, v->data + v->len * v->elem_size, v->elem_size);
      return true;
  }

  size_t vec_len(const vec *v) { return v->len; }

  void vec_free(vec *v) {
      free(v->data);
      v->data = nullptr;
      v->len = v->cap = 0;
  }
  C
  cy-build .
```

````mistakes
The tempting shortcut in `vec_at` is to skip the bounds check, or to bound by `cap` instead of
`len`. Either way the vector hands back an address past what it has written. Skip the check,
and a read past the block is one AddressSanitizer catches the moment it happens. To see it,
copy the project with `cp -r ~/lab/project-containers/containers ~/vecbug`, delete the
`if (i >= v->len)` line from the copy's `vec.c`, and replace the copy's `main.c` with this one,
which reads one past the fourth element:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    vec v = vec_new(sizeof(int));
    for (int i = 1; i <= 4; i++) vec_push(&v, &i);   /* fills the first block of four */
    int x = *(int *)vec_at(&v, 4);                    /* one past the last element */
    printf("%d\n", x);
    vec_free(&v);
    return 0;
}
```

```console
$ cd ~/vecbug
$ gcc -std=c23 -g -fsanitize=address *.c -o vecbug
$ ./vecbug
=================================================================
==29679==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfc1fb05e0020 at pc 0xaaaae1671424 bp 0xffffeb63dfe0 sp 0xffffeb63dfd0
READ of size 4 at 0xfc1fb05e0020 thread T0
    #0 0xaaaae1671420 in main /home/learner/vecbug/main.c:7
…
0xfc1fb05e0020 is located 0 bytes after 16-byte region [0xfc1fb05e0010,0xfc1fb05e0020)
allocated by thread T0 here:
    #0 0xffffb15b64e0 in realloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:81
    #1 0xaaaae1671c14 in vec_grow /home/learner/vecbug/vec.c:11
    #2 0xaaaae1671d0c in vec_push /home/learner/vecbug/vec.c:19
    #3 0xaaaae16712dc in main /home/learner/vecbug/main.c:6
…
```

The run is from an Arm64 machine, and the cut lines are the C library frames, the summary and
the shadow memory dump. "0 bytes after 16-byte region" is the sanitizer telling you the exact
shape of the mistake. The block holds four ints, and the read landed on the first byte past
its end. The allocation trace names `vec_grow` on line 11, the `realloc`, called from the push
on `main.c` line 6. Bounding by `cap` is the quieter bug. An index between `len` and `cap` stays
inside the block, so AddressSanitizer says nothing, and the caller reads bytes nobody wrote.
The check `i >= v->len` is not defensive clutter. It is the invariant that makes an element
address safe to return.
````
