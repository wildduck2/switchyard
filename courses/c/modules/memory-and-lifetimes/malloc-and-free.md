---
id: malloc-and-free
title: malloc, calloc, realloc, free
summary: Ask the allocator for heap memory with malloc, calloc and realloc, always check whether it failed, release it with free, and grow a buffer that outlives any stack frame.
minutes: 18
objectives:
  - Allocate heap memory with malloc and calloc and release it with free
  - Check every allocation for failure before using the pointer
  - Grow a block with realloc without losing it or leaking it
sources:
  - title: "cppreference: malloc, calloc, realloc, free"
    url: https://en.cppreference.com/w/c/memory/malloc
  - title: "Effective C, 2nd edition: Dynamically Allocated Memory"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "malloc(3) manual page"
    url: https://man7.org/linux/man-pages/man3/malloc.3.html
resources:
  - title: "Beej's Guide to C: Manual Memory Allocation"
    url: https://beej.us/guide/bgc/html/split/manual-memory-allocation.html
    kind: guide
    note: A worked tour of the same four functions with more examples.
---

The stack lifetime you just met is a cage: an object dies with the call that made it. When
you need memory that outlives the frame that asked for it, or whose size you only learn at
run time, you take it from the **heap**, the region the allocator manages. The heap is the
one storage duration the language does not end for you, so it comes with a contract: what
you take you must give back, exactly once, and not touch after. This lesson is the four
functions that make up that contract and the discipline of checking they worked.

## Taking and returning a block

**`malloc(n)`** asks for `n` bytes and returns a pointer to them, or `nullptr` if the
request cannot be met. The bytes are uninitialized. **`free(p)`** hands the block back. The
request's size is usually `count * sizeof *p`, written that way so the element size follows
the pointer's type and you never hard-code it.

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    size_t n = 4;
    int *counts = malloc(n * sizeof *counts);   // n ints, contents unknown
    if (counts == nullptr) {                     // always check
        perror("malloc");
        return 1;
    }
    for (size_t i = 0; i < n; i++) counts[i] = (int)(i * i);
    for (size_t i = 0; i < n; i++) printf("%d ", counts[i]);
    printf("\n");
    free(counts);                                // give it back
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
0 1 4 9
```

Four rules are already in that program. The size is `n * sizeof *counts`, not `n * 4`. The
return is checked against `nullptr` before any use, because a failed `malloc` returns null
and dereferencing it is a crash. Every byte is written before it is read, since `malloc`
does not zero. And the block is freed once, at the end. **`calloc(n, size)`** does the same
as `malloc` but takes the count and element size separately, checks their product for
overflow, and zeroes the memory, which is what you want for an array of counters:

```c
int *hist = calloc(n, sizeof *hist);   // n ints, every one 0
```

## Checking for failure, and why

A real failure is rare on a desktop but not impossible, and the check costs one line.
Forcing one shows the shape of the failure path:

```c
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

int main(int argc, char **argv) {
    size_t huge = (size_t)SIZE_MAX / (argc > 9 ? 2 : 1);  // compiler cannot fold
    (void)argv;
    void *p = malloc(huge);
    if (p == nullptr) {
        perror("malloc");
        return 1;
    }
    free(p);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
malloc: Cannot allocate memory
```

`perror` prints your message, a colon, and the text for the current `errno`, which
`malloc` sets on failure. The point is not the giant request; it is that the one `if` turns
an impossible allocation into a clean exit instead of a null dereference three lines later.

## Growing a block with realloc

When a buffer fills and you need more, **`realloc(p, newsize)`** resizes the block `p`
points at. It may extend the block in place, or move it to a bigger spot and copy the old
contents, so the address it returns can differ from the one you passed. Here a buffer of
packet ids doubles its capacity as it fills, the common growable-array pattern:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    size_t cap = 2;
    size_t len = 0;
    int *ids = malloc(cap * sizeof *ids);
    if (ids == nullptr) { perror("malloc"); return 1; }

    for (int packet = 10; packet <= 50; packet += 10) {
        if (len == cap) {
            cap *= 2;
            int *grown = realloc(ids, cap * sizeof *ids);
            if (grown == nullptr) { free(ids); return 1; }   // keep the old block
            ids = grown;
        }
        ids[len++] = packet;
    }

    printf("len=%zu cap=%zu\n", len, cap);
    for (size_t i = 0; i < len; i++) printf("%d ", ids[i]);
    printf("\n");
    free(ids);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
len=5 cap=8
10 20 30 40 50
```

The capacity went 2, 4, 8 as five ids arrived, and `realloc` preserved the earlier values
across each move. The critical line is the failure check: `realloc`'s result goes into a
*new* pointer, `grown`. If the resize fails, `realloc` returns null and leaves the original
block untouched, so `ids` still points at your data and can be freed. Writing `ids =
realloc(ids, ...)` instead would overwrite `ids` with null on failure and leak the block
you still owned. That one habit, resize into a fresh variable, is the realloc rule.

Three smaller facts round out the four functions. `free(nullptr)` is defined and does
nothing, so a cleanup path need not guard it. After `free(p)`, the pointer `p` still holds
the old address but must not be used; setting `p = nullptr` after freeing makes a later
stray use a clean null crash instead of a use-after-free. And every block from `malloc`,
`calloc` or `realloc` is freed by exactly one `free`: zero frees leak it, two free it twice.

## Check yourself

```quiz
id: malloc-contents
question: What is in the memory that `malloc(16)` returns?
options:
  - text: Indeterminate bytes; you must write them before you read them.
    correct: true
    why: "`malloc` does not initialize; reading before writing is undefined. Use `calloc` for zeroed memory."
  - text: All zero bytes.
    why: That is `calloc`; plain `malloc` leaves the contents unspecified.
  - text: The bytes of whatever was freed there last, guaranteed.
    why: The contents are indeterminate, not a guaranteed copy of anything.
  - text: A run of `0xFF` bytes.
    why: There is no such guarantee; the bytes are simply indeterminate.
explain: "`malloc` gives uninitialized memory. Write before reading, or use `calloc`, which zeroes it."
```

```quiz
id: trace-realloc-pattern
question: "Why is `ptr = realloc(ptr, bigger);` dangerous, while `tmp = realloc(ptr, bigger); if (tmp) ptr = tmp;` is safe?"
options:
  - text: On failure `realloc` returns null but keeps the old block; the first form overwrites the only pointer to it and leaks it.
    correct: true
    why: The safe form keeps `ptr` valid when `realloc` fails, so the block can still be freed.
  - text: "`realloc` cannot take the same pointer it returns."
    why: It can; the issue is losing the old pointer if the call returns null.
  - text: The first form frees the block twice.
    why: It does not double free; it leaks by dropping the pointer on failure.
  - text: They behave identically; the second is just longer.
    why: They differ precisely when `realloc` fails and returns null.
explain: "`realloc` leaves the original block alive on failure, so capture its result in a new pointer before reassigning."
```

```quiz
id: double-free-count
question: A block came from one `malloc`. How many times must `free` be called on it over the program's life?
options:
  - text: Exactly once.
    correct: true
    why: Zero frees leak the block; two frees are a double free, which is undefined.
  - text: Zero; the program exit frees everything.
    why: The OS reclaims memory at exit, but relying on that is a leak in any longer-lived program.
  - text: Once per pointer that was aimed at it.
    why: Ownership is per block, not per pointer; the block is freed once no matter how many pointers saw it.
  - text: "Twice: once to mark it, once to release it."
    why: A second `free` on the same block is a double free, a bug, not a step.
explain: Each allocated block is freed exactly once. Not at all is a leak; twice is undefined behaviour.
```

## Build it yourself

```task
id: make-range
title: Return a heap array the caller owns
goal: |
  In `~/lab/memory-and-lifetimes/range`, finish `make_range()` in `range.c` so it returns
  a heap-allocated array holding `lo, lo+1, ..., hi` and writes the element count through
  `len`. It must allocate with `malloc`, check the result, fill the array, and return it;
  on an empty range (`hi < lo`) it sets `*len` to 0 and returns `nullptr`. The caller frees
  what you return. The starter returns nothing yet.
hints:
  - "The count is `(hi - lo) + 1` when `hi >= lo`."
  - "Allocate `n * sizeof *v` with `malloc`, and return `nullptr` if it fails after setting `*len = 0`."
folder: /home/learner/lab/memory-and-lifetimes/range
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/range
  cd /home/learner/lab/memory-and-lifetimes/range
  [ -f range.h ] || cat > range.h <<'H'
  #include <stddef.h>
  int *make_range(int lo, int hi, size_t *len);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include <stdlib.h>
  #include "range.h"
  int main(void) {
      size_t n = 0;
      int *v = make_range(10, 14, &n);
      if (v == nullptr) return 1;
      for (size_t i = 0; i < n; i++) printf("%d ", v[i]);
      printf("\n");
      free(v);
      return 0;
  }
  M
  [ -f range.c ] || cat > range.c <<'C'
  #include <stdlib.h>
  #include "range.h"

  int *make_range(int lo, int hi, size_t *len) {
      (void)lo; (void)hi;
      *len = 0;
      return nullptr;   /* TODO: allocate, fill, and return the array */
  }
  C
checks:
  - name: the program prints the filled range
    run: cy-run /home/learner/lab/memory-and-lifetimes/range
    expect: "10 11 12 13 14"
  - name: the array holds the right values and length
    run: |
      cy-test /home/learner/lab/memory-and-lifetimes/range <<'T'
      #include <cy/assert.h>
      #include <stdlib.h>
      #include "range.h"
      CY_TEST(range) {
          size_t n = 0;
          int *v = make_range(3, 7, &n);
          CY_ASSERT(v != nullptr);
          CY_ASSERT_EQ(n, 5);
          CY_ASSERT_EQ(v[0], 3);
          CY_ASSERT_EQ(v[4], 7);
          free(v);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-lifetimes/range
  cat > range.c <<'C'
  #include <stdlib.h>
  #include "range.h"

  int *make_range(int lo, int hi, size_t *len) {
      if (hi < lo) { *len = 0; return nullptr; }
      size_t n = (size_t)(hi - lo) + 1;
      int *v = malloc(n * sizeof *v);
      if (v == nullptr) { *len = 0; return nullptr; }
      for (size_t i = 0; i < n; i++) v[i] = lo + (int)i;
      *len = n;
      return v;
  }
  C
  cy-build .
```

````mistakes
A `free` is for heap blocks only. Passing it an automatic array is a different bug the
compiler can see:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:4:5: warning: 'free' called on unallocated object 'arr' [-Wfree-nonheap-object]
    4 |     free(arr);       // not heap memory
      |     ^~~~~~~~~
main.c:3:9: note: declared here
    3 |     int arr[4] = {0};
      |         ^~~
```

`-Wfree-nonheap-object` caught that `arr` is a stack array, not something `malloc` handed
out; calling `free` on it corrupts the allocator. Only pointers returned by `malloc`,
`calloc` or `realloc` go to `free`, and each goes exactly once.
````
