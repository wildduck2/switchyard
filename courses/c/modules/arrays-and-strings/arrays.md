---
id: arrays
title: Arrays
summary: Declare and index a fixed-size array, initialize it fully or in part, and set chosen elements by their index with designated initializers.
minutes: 16
objectives:
  - Declare and index an array, and compute its element count with sizeof
  - Initialize an array fully, in part (the rest zero), or by named index
  - Know that indexing outside an array's bounds is undefined behaviour
sources:
  - title: "cppreference: Array declaration"
    url: https://en.cppreference.com/w/c/language/array
  - title: "cppreference: Array initialization"
    url: https://en.cppreference.com/w/c/language/array_initialization
  - title: "Modern C, 3rd edition: Basic values and data"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "Beej's Guide to C: Arrays"
    url: https://beej.us/guide/bgc/html/split/arrays.html
    kind: guide
    note: A relaxed second pass over declaring, indexing and initializing arrays.
---

An *array* in C is a fixed number of values of one type, laid out end to end in memory
with nothing between them. The count is fixed when the array is created and never
changes. No length is stored alongside it, and nothing checks the bounds when you index
it. The bare layout is the reason to use one. An array is its elements and nothing else,
so a row of samples, a lookup table or a packet's bytes map onto it with no overhead.
This lesson is about declaring an array, reaching its elements and filling it when it is
created.

## Declaring and indexing

Write the element type, a name and the count in square brackets, and index from zero
with `[]`. Here is a window of latency samples:

```c
#include <stdio.h>

int main(void) {
    int latency[5] = {12, 9, 30, 7, 15};

    for (int i = 0; i < 5; i++) {
        printf("sample %d: %d ms\n", i, latency[i]);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra arr.c -o arr
$ ./arr
sample 0: 12 ms
sample 1: 9 ms
sample 2: 30 ms
sample 3: 7 ms
sample 4: 15 ms
```

`latency[0]` is the first element and `latency[4]` the last. There is no
`latency[5]`, because a five-element array has indices 0 through 4, and reading or
writing `latency[5]` is *undefined behaviour*. The standard places no requirement on
what happens. The program may print garbage, crash, or appear to work and fail later.
Nothing in the language stops you, so keeping every index in range is your job.

## The element count, from the array itself

You do not have to write the `5` by hand. For a real array, as opposed to a pointer, a
distinction the next lesson makes clear, `sizeof` gives the total size in bytes, and
dividing by the size of one element gives the count:

```c
int latency[5] = {12, 9, 30, 7, 15};
size_t n = sizeof latency / sizeof latency[0];   /* 20 / 4 = 5 */
```

Write the loop bound as `sizeof latency / sizeof latency[0]`, and it stays correct when
you add or remove an initializer. The result has type `size_t`, the unsigned type the
language uses for sizes and counts.

## Initializing: full, partial, and none

The braces after `=` are the *initializer list*. You can give every element, give
some, or let the compiler size the array from the list:

```c
#include <stdio.h>

int main(void) {
    int window[8] = {3, 7};          /* the remaining six are zero */
    int full[]    = {1, 1, 2, 3, 5}; /* size deduced: 5 */

    printf("window has %d ints:", (int)(sizeof window / sizeof window[0]));
    for (int i = 0; i < 8; i++) printf(" %d", window[i]);
    printf("\n");

    printf("full has %d ints:", (int)(sizeof full / sizeof full[0]));
    for (int i = 0; i < 5; i++) printf(" %d", full[i]);
    printf("\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra init.c -o init
$ ./init
window has 8 ints: 3 7 0 0 0 0 0 0
full has 5 ints: 1 1 2 3 5
```

Two rules are worth remembering. First, a partial initializer sets the rest to zero,
so `int window[8] = {3, 7}` leaves six zeros, and `int zeros[100] = {0}`, or `= {}` in
C23, zeroes the whole array. Second, `int full[] = {1, 1, 2, 3, 5}`, with empty
brackets, takes its size from the list, so the count follows the data instead of being
repeated by hand.

## Designated initializers: set elements by index

When an array is mostly one value with a few exceptions, naming the exceptions by index
is clearer than counting commas. A *designated initializer* writes `[index] = value`
inside the braces, and everything you do not name is zero. Here is a table that maps an
ASCII code to whether it is a vowel. Only five entries are set, and the other 123
default to zero:

```c
#include <stdio.h>

int main(void) {
    /* which ASCII codes are vowels; every other entry defaults to 0 */
    int is_vowel[128] = {
        ['a'] = 1, ['e'] = 1, ['i'] = 1, ['o'] = 1, ['u'] = 1,
    };
    const char *word = "queue";
    for (const char *p = word; *p; p++)
        printf("%c: %d\n", *p, is_vowel[(unsigned char)*p]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra vowels.c -o vowels
$ ./vowels
q: 0
u: 1
e: 1
u: 1
e: 1
```

The index in brackets is an ordinary integer constant, so `['a']` means index 97, the
code for the letter `a`. A designated table like this is the usual way to build a small,
fast lookup, because the index does the work a chain of comparisons would otherwise do.
The `(unsigned char)` cast on the index is there because a plain `char` is negative for
bytes above 127 on x86-64, and a negative index is out of bounds. The cast keeps the
index from 0 to 255, so this 128-entry table is safe only for ASCII text, like the word
here. A table meant for any byte needs 256 entries.

## Check yourself

```quiz
id: zero-fill
question: "`int buf[6] = {4, 5};` What are `buf[2]` through `buf[5]`?"
options:
  - text: All zero.
    correct: true
    why: A partial initializer sets every element you do not list to zero.
  - text: Uninitialized, holding whatever was in memory.
    why: That is true for `int buf[6];` with no initializer, but any initializer list zero-fills the rest.
  - text: Equal to the last listed value, 5.
    why: C does not repeat the final value, and unlisted elements are zero.
  - text: A compile error, because the list is too short.
    why: A short list is allowed. Too many elements is the mistake the compilers warn about.
explain: An initializer list that is shorter than the array fills the remaining elements with zero.
```

```quiz
id: designated-trace
question: "`int a[4] = {[3] = 9, [1] = 2};` then `printf(\"%d %d %d %d\\n\", a[0], a[1], a[2], a[3]);`. What prints, or is it undefined?"
options:
  - text: "`0 2 0 9`"
    correct: true
    why: The designators set a[1] to 2 and a[3] to 9, and the unnamed a[0] and a[2] are zero.
  - text: "`9 2 0 0`"
    why: The values go to the named indices, not in the order written, so a[3] is 9, not a[0].
  - text: "`2 9 0 0`"
    why: The designators name indices 3 and 1, not 0 and 1.
  - text: It is undefined behaviour.
    why: Designated initializers in any order are well defined, and unnamed elements are zero.
explain: "`[3] = 9` and `[1] = 2` set those two elements, and the rest are zero. The order in the braces does not matter."
```

```quiz
id: out-of-bounds
question: "`int q[4];` Which access is undefined behaviour?"
options:
  - text: "`q[4] = 0;`"
    correct: true
    why: Valid indices are 0 through 3, so q[4] is one past the end, outside the array.
  - text: "`q[3] = 0;`"
    why: Index 3 is the last valid element of a four-element array.
  - text: "`q[0] = 0;`"
    why: Index 0 is the first element.
  - text: "`int *p = &q[0];`"
    why: Taking the address of the first element is fine, because nothing is read or written out of bounds.
explain: An N-element array has indices 0 through N-1. Indexing at N or beyond is undefined behaviour, and the compiler does not stop you.
```

## Build it yourself

```task
id: opcode-costs
title: A cost table with designated initializers
goal: |
  In `~/lab/arrays-and-strings/costs`, finish `op_cost()` in `cost.c` so it returns
  the cost of an opcode. Build a `static const int` table of 8 entries with designated
  initializers, where every opcode costs 1, except that opcode 6 costs 10 and opcode 7
  costs 40. For an opcode outside 0 through 7, return -1. Index the table instead of
  writing a chain of `if`s.
hints:
  - "A designated initializer names an index, as in `[6] = 10`. Unlisted entries are zero, so set the 1s too. The simplest way is to list `[0]=1 ... [5]=1, [6]=10, [7]=40`."
  - "Guard the range first: `if (op < 0 || op > 7) return -1;`"
  - "The table count is `sizeof table / sizeof table[0]`."
folder: /home/learner/lab/arrays-and-strings/costs
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/costs
  cd /home/learner/lab/arrays-and-strings/costs
  [ -f cost.h ] || cat > cost.h <<'H'
  int op_cost(int op);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "cost.h"
  int main(void) {
      for (int op = 0; op < 8; op++) printf("%d ", op_cost(op));
      printf("\n");
      return 0;
  }
  M
  [ -f cost.c ] || cat > cost.c <<'C'
  #include "cost.h"

  int op_cost(int op) {
      (void)op;
      return 0;   /* TODO: index a designated-initializer cost table */
  }
  C
checks:
  - name: costs are right for every opcode and out-of-range is -1
    run: |
      cy-test /home/learner/lab/arrays-and-strings/costs <<'T'
      #include <cy/assert.h>
      #include "cost.h"
      CY_TEST(costs) {
          CY_ASSERT_EQ(op_cost(0), 1);
          CY_ASSERT_EQ(op_cost(5), 1);
          CY_ASSERT_EQ(op_cost(6), 10);
          CY_ASSERT_EQ(op_cost(7), 40);
          CY_ASSERT_EQ(op_cost(-1), -1);
          CY_ASSERT_EQ(op_cost(8), -1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/costs
  cat > cost.c <<'C'
  #include "cost.h"

  int op_cost(int op) {
      static const int cost[8] = {
          [0] = 1, [1] = 1, [2] = 1, [3] = 1,
          [4] = 1, [5] = 1, [6] = 10, [7] = 40,
      };
      if (op < 0 || op >= (int)(sizeof cost / sizeof cost[0]))
          return -1;
      return cost[op];
  }
  C
  cy-build .
```

````mistakes
Both compilers catch more initializers than the array can hold, but they word it
differently. GCC names no warning flag:

```console
$ gcc -std=c23 -Wall -Wextra excess.c -o excess
excess.c: In function 'main':
excess.c:4:30: warning: excess elements in array initializer
    4 |     int slots[3] = {1, 2, 3, 4};   /* one too many */
      |                              ^
excess.c:4:30: note: (near initialization for 'slots')
```

Clang gives the same warning and names the flag that controls it,
`-Wexcess-initializers`:

```console
$ clang -std=c23 -Wall -Wextra excess.c -o excess
excess.c:4:30: warning: excess elements in array initializer [-Wexcess-initializers]
    4 |     int slots[3] = {1, 2, 3, 4};   /* one too many */
      |                              ^
1 warning generated.
```

The extra `4` is dropped, not stored past the array. Widen the array, remove the
element, or let `int slots[] = {1, 2, 3, 4};` size itself from the list.
````
