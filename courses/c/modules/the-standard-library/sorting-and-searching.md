---
id: sorting-and-searching
title: qsort and bsearch
summary: "Sort an array with the standard qsort and search a sorted one with bsearch, by writing the comparison function they call, and see why the classic subtract-the-two comparator is a bug."
minutes: 16
objectives:
  - Sort any array with qsort by writing a correct comparison function
  - Search a sorted array with bsearch and read the pointer it returns
  - Explain why a comparator that subtracts two ints is wrong, and write one that is not
sources:
  - title: "cppreference: qsort"
    url: https://en.cppreference.com/w/c/algorithm/qsort
  - title: "cppreference: bsearch"
    url: https://en.cppreference.com/w/c/algorithm/bsearch
  - title: "Effective C, 2nd edition: Standard library"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "N3220 (C23 working draft): 7.24 General utilities <stdlib.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
    kind: spec
    note: The clause that specifies qsort and bsearch, including that qsort is not required to be stable.
  - title: "man7: qsort(3)"
    url: https://man7.org/linux/man-pages/man3/qsort.3.html
    kind: reference
    note: The glibc manual page, with its own worked comparator examples.
---

Every language you have used can sort a list, and most hide the comparison behind an
interface or an operator. C hides nothing. The standard sort, `qsort` from `<stdlib.h>`,
works on an array of any element type, and it learns how to order two elements the only way
C offers. You hand it a function it calls whenever it needs to know which of two elements
comes first. Getting that function right is the whole job, and the most natural-looking
version of it is broken. This lesson sorts a buffer of packet latencies, searches it, and
then meets the bug.

## qsort takes a function

`qsort` knows nothing about your element type. You tell it four things, the array, how many
elements it has, how many bytes one element is, and a *comparison function*, or comparator,
that it calls to order them. Here is `sort.c`:

```c
#include <stdio.h>
#include <stdlib.h>

/* qsort hands the comparator pointers to two elements; cast and compare. */
static int cmp_int(const void *a, const void *b) {
    int x = *(const int *)a;
    int y = *(const int *)b;
    if (x < y) return -1;
    if (x > y) return 1;
    return 0;
}

int main(void) {
    int lat[] = { 42, 7, 7, 128, 3, 64 };   /* latencies in ms */
    size_t n = sizeof lat / sizeof lat[0];
    qsort(lat, n, sizeof lat[0], cmp_int);
    for (size_t i = 0; i < n; i++) printf("%d%s", lat[i], i + 1 < n ? " " : "\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sort.c -o sort
$ ./sort
3 7 7 42 64 128
```

The comparator's signature is fixed. It takes two `const void *` and returns an `int`.
`qsort` passes the address of an element, not the element, so the first move in every
comparator is to cast the `void *` back to a pointer to your real type and dereference it.
The return value is a convention, not a number anyone reads directly. Negative means the
first element sorts before the second, positive means after, and zero means they compare
equal. The two `7`s bring up the one guarantee `qsort` does not give. Two equal `int`s look
the same, so you cannot see it here, but `qsort` is not required to keep equal elements in
their original order, which means it is not a *stable* sort. That matters as soon as the
elements are structs that compare equal on one field and differ on another.

## bsearch searches a sorted array

A sorted array can be searched by halving, and `bsearch` does exactly that with the same
comparator. It takes a pointer to the key, then the same array, count, size and function,
and returns a pointer to a matching element, or a null pointer if there is none.
`search.c` sorts the same latencies and then looks for two of them:

```c
#include <stdio.h>
#include <stdlib.h>

static int cmp_int(const void *a, const void *b) {
    int x = *(const int *)a;
    int y = *(const int *)b;
    if (x < y) return -1;
    if (x > y) return 1;
    return 0;
}

int main(void) {
    int lat[] = { 42, 7, 7, 128, 3, 64 };   /* latencies in ms */
    size_t n = sizeof lat / sizeof lat[0];
    qsort(lat, n, sizeof lat[0], cmp_int);   /* bsearch needs the sorted order */

    int key = 64;
    int *hit = bsearch(&key, lat, n, sizeof lat[0], cmp_int);
    printf("found %d at index %td\n", *hit, hit - lat);

    int miss = 100;
    int *none = bsearch(&miss, lat, n, sizeof lat[0], cmp_int);
    printf("100 found? %s\n", none ? "yes" : "no");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra search.c -o search
$ ./search
found 64 at index 4
100 found? no
```

Two things matter. The array must already be sorted by the same order the comparator
defines, or `bsearch` gives nonsense, because it trusts the order to decide which half to
look in. And the result is a pointer into the array, so subtracting the array's start gives
the index, a `ptrdiff_t` that the `%td` conversion prints. A null result is how a miss is
reported, so always check it before you dereference. The program above dereferences `hit`
without a check only because it knows 64 is there.

## The comparator bug you will write

This is the comparator almost everyone writes first, because it is shorter and looks
clever:

```c
/* WRONG: a - b overflows when the values are far apart. */
static int cmp_bad(const void *a, const void *b) {
    return *(const int *)a - *(const int *)b;
}
```

The idea is that `a - b` is negative when `a < b`, positive when `a > b`, and zero when they
are equal, which is exactly the convention. It works for small numbers. It breaks the moment
the two values are far enough apart that their difference does not fit in an `int`.
Subtracting a large negative from a large positive overflows, and signed integer overflow is
undefined behaviour. The result can have any sign at all, so `qsort` is told the wrong order
and leaves the array scrambled. The correct comparator never subtracts, it compares.

```c
/* RIGHT: compare, never subtract. */
static int cmp_good(const void *a, const void *b) {
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}
```

`(x > y) - (x < y)` is the whole trick. Each comparison is 0 or 1, so the expression is
`1 - 0`, positive, when `x > y`, `0 - 1`, negative, when `x < y`, and `0` when they are
equal, with no arithmetic on the values themselves that could overflow. `bug.c` puts the two
comparators side by side on values that are far apart:

```c
#include <stdio.h>
#include <stdlib.h>

/* WRONG: a - b overflows when the values are far apart. */
static int cmp_bad(const void *a, const void *b) {
    return *(const int *)a - *(const int *)b;
}

/* RIGHT: compare, never subtract. */
static int cmp_good(const void *a, const void *b) {
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}

int main(void) {
    int a[] = { 2000000000, -2000000000, 0 };
    qsort(a, 3, sizeof a[0], cmp_bad);
    printf("bad : %d %d %d\n", a[0], a[1], a[2]);

    int b[] = { 2000000000, -2000000000, 0 };
    qsort(b, 3, sizeof b[0], cmp_good);
    printf("good: %d %d %d\n", b[0], b[1], b[2]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bug.c -o bug
$ ./bug
bad : 2000000000 -2000000000 0
good: -2000000000 0 2000000000
```

The bad comparator left the array unsorted. `2000000000` sits before `-2000000000` because
the overflowed subtraction reported the wrong sign. The good one sorted it. Neither GCC nor
Clang warns at compile time, because the overflow happens at run time and only on some
inputs, which is exactly why this bug reaches production.

## Check yourself

```quiz
id: comparator-return
question: A comparator is called with pointers to elements `x` and `y`, and `x` should sort before `y`. What must it return?
options:
  - text: A negative int.
    correct: true
    why: Negative means the first argument sorts before the second, and the exact value does not matter.
  - text: "-1 exactly."
    why: Any negative value works, because qsort reads only the sign.
  - text: A positive int.
    why: Positive means the first sorts after the second, the opposite order.
  - text: "0."
    why: Zero means the two compare equal, so their order is left unspecified.
explain: "qsort and bsearch read only the sign of the return value, negative, zero or positive for before, equal or after."
```

```quiz
id: trace-subtract-overflow
question: "`cmp` does `return *(const int*)a - *(const int*)b;`. It is called with `a` pointing at `2000000000` and `b` at `-2000000000`. What is defined to happen?"
options:
  - text: Nothing is defined, because the subtraction overflows a signed int, which is undefined behaviour.
    correct: true
    why: 2000000000 - (-2000000000) is 4000000000, past INT_MAX, and signed overflow is undefined.
  - text: It returns a large positive int, so the order is correct.
    why: The overflow is undefined. The sign that comes out cannot be relied on, and here it is wrong.
  - text: It returns 0, so the elements are treated as equal.
    why: There is no rule making an overflowed result zero, and the behaviour is undefined.
  - text: The compiler rejects it at build time.
    why: The operands are only known at run time, so neither compiler can diagnose the overflow while compiling.
explain: "Subtracting to compare overflows for far-apart values. Use `(x > y) - (x < y)`, which never does arithmetic that can overflow."
```

## Build it yourself

```task
id: sort-packets
title: Order packets by size, correctly
goal: |
  In `~/lab/the-standard-library/packets`, finish `by_size()` in `by_size.c` so that
  `qsort` orders an array of `struct packet` from smallest `size` to largest. The sizes
  include values far enough apart that a subtract-based comparator would overflow, so
  write one that compares instead. The header and a test define the struct.
hints:
  - "Cast each `const void *` to `const struct packet *` and read its `size` field."
  - "`(x > y) - (x < y)` returns -1, 0 or 1 without ever subtracting the values."
folder: /home/learner/lab/the-standard-library/packets
setup: |
  mkdir -p /home/learner/lab/the-standard-library/packets
  cd /home/learner/lab/the-standard-library/packets
  [ -f packet.h ] || cat > packet.h <<'H'
  struct packet { int size; };
  void sort_packets(struct packet *a, unsigned long n);
  H
  [ -f by_size.c ] || cat > by_size.c <<'C'
  #include <stdlib.h>
  #include "packet.h"

  /* BUG: subtracting two ints overflows when they are far apart. */
  static int by_size(const void *a, const void *b) {
      return ((const struct packet *)a)->size - ((const struct packet *)b)->size;
  }

  void sort_packets(struct packet *a, unsigned long n) {
      qsort(a, n, sizeof *a, by_size);
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "packet.h"
  int main(void) {
      struct packet p[] = {{64}, {1500}, {40}};
      sort_packets(p, 3);
      printf("%d %d %d\n", p[0].size, p[1].size, p[2].size);
      return 0;
  }
  M
checks:
  - name: packets sort by size, even far-apart ones
    run: |
      cy-test /home/learner/lab/the-standard-library/packets <<'T'
      #include <cy/assert.h>
      #include "packet.h"
      CY_TEST(sorts_ascending) {
          struct packet p[] = {{2000000000}, {-2000000000}, {0}, {1500}, {40}};
          sort_packets(p, 5);
          CY_ASSERT_EQ(p[0].size, -2000000000);
          CY_ASSERT_EQ(p[1].size, 0);
          CY_ASSERT_EQ(p[2].size, 40);
          CY_ASSERT_EQ(p[3].size, 1500);
          CY_ASSERT_EQ(p[4].size, 2000000000);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-standard-library/packets
  cat > by_size.c <<'C'
  #include <stdlib.h>
  #include "packet.h"

  static int by_size(const void *a, const void *b) {
      int x = ((const struct packet *)a)->size;
      int y = ((const struct packet *)b)->size;
      return (x > y) - (x < y);
  }

  void sort_packets(struct packet *a, unsigned long n) {
      qsort(a, n, sizeof *a, by_size);
  }
  C
  cy-build .
```

````mistakes
The subtract-based comparator does not crash or warn on its own. Build `bug.c` under the
undefined-behaviour sanitizer and run it on far-apart values, and the bug finally names
itself:

```console
$ gcc -g -fsanitize=undefined bug.c -o bugu && ./bugu
bug.c:6:28: runtime error: signed integer overflow: 2000000000 - -2000000000 cannot be represented in type 'int'
bad : 2000000000 -2000000000 0
good: -2000000000 0 2000000000
```

UBSan points at the exact subtraction, line 6, column 28, where the `-` sits, and says the
value does not fit in an `int`. By default it reports and carries on, so the two result lines
still follow. This is why the course builds your tests with the sanitizers. A comparator that
passes a few small examples can still carry this overflow, and only a run on the wrong input,
with the right tool, reveals it.
````
