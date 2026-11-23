---
id: vlas
title: Variable-length arrays
summary: Size an array from a value computed at run time, pass a 2D array whose bounds are runtime values, and weigh the stack cost and the crash a large size can cause.
minutes: 15
objectives:
  - Declare a VLA whose length is a run-time value, and know sizeof is then computed at run time
  - Use a variably modified parameter type to pass a 2D array with runtime bounds
  - Know the stack-overflow danger of a large or unchecked VLA length
sources:
  - title: "cppreference: Array declaration (variable-length arrays)"
    url: https://en.cppreference.com/w/c/language/array
  - title: "Modern C, 3rd edition: More involved processing and control"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "The C standard (N3220 draft)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "SEI CERT C: ARR32-C, Ensure size arguments for VLAs are in a valid range"
    url: https://wiki.sei.cmu.edu/confluence/display/c/ARR32-C.+Ensure+size+arguments+for+variable+length+arrays+are+in+a+valid+range
    kind: reference
    note: Why an unchecked VLA length is a security bug, with the attack it enables.
---

Every array so far had a size the compiler knew. A *variable-length array*, or VLA, is
an array whose length is an ordinary run-time value, worked out when control reaches
the declaration. It lives on the stack like any local, but its size is not fixed in the
program. That makes it convenient for a scratch buffer whose size depends on the input,
and dangerous for the same reason, because the size can be anything, including far
more than the stack holds. Since C11, a compiler does not have to support VLAs on the
stack, so this lesson is as much about when not to use one.

## A length chosen at run time

Declare it like any array, but with a length that is not a constant. Here the length
comes from a function parameter, so the compiler cannot know it:

```c
#include <stdio.h>

/* n is known only at run time, so scratch is a VLA sized when the function runs */
int largest_square_below(int n) {
    int scratch[n];
    printf("sizeof scratch = %zu bytes (%d ints)\n", sizeof scratch, n);
    for (int i = 0; i < n; i++) scratch[i] = i * i;
    return scratch[n - 1];
}

int main(int argc, char **argv) {
    (void)argv;
    int n = argc;                 /* a value the compiler cannot predict */
    printf("last square = %d\n", largest_square_below(n));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra vla.c -o vla
$ ./vla a b c
sizeof scratch = 16 bytes (4 ints)
last square = 9
```

Run with three arguments, `argc` is 4, and `scratch` is four ints. The interesting
line is `sizeof scratch`. For every other array `sizeof` is a compile-time constant,
but for a VLA it is computed at run time, because the size is not known until the array
exists. Here it reports 16, four 4-byte ints.

A VLA must be a plain local variable. It cannot be `static`, cannot live at file
scope, and cannot have an initializer list with values, because the compiler would need
its size to lay those out ahead of time. C23 does allow the empty initializer, `= {}`,
which zeroes a VLA.

## Variably modified types: a 2D array with runtime bounds

The main use is passing a multidimensional array whose column count is not a
constant. The previous lesson needed the column count written into the parameter type.
With a VLA type, the bounds can be parameters, named right there in the declaration. A
type built from a run-time size like this is a *variably modified type*:

```c
#include <stdio.h>

/* rows and cols come before the array, so m[i][j] can be indexed: a
   variably modified type, the parameter's type depends on a runtime value */
int cell_sum(int rows, int cols, int m[rows][cols]) {
    int sum = 0;
    for (int i = 0; i < rows; i++)
        for (int j = 0; j < cols; j++)
            sum += m[i][j];
    return sum;
}

int main(void) {
    int rows = 2, cols = 3;
    int board[rows][cols];        /* a 2D VLA */
    for (int i = 0; i < rows; i++)
        for (int j = 0; j < cols; j++)
            board[i][j] = i * cols + j;
    printf("sum = %d\n", cell_sum(rows, cols, board));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra board.c -o board
$ ./board
sum = 15
```

The parameters `rows` and `cols` come before `m` so that the compiler can use them in
`m[rows][cols]`. Now `m[i][j]` is addressed as `i * cols + j`, with `cols` a value
instead of a constant. This is the clean way to hand a function a grid whose width is
not known until the program runs, without flattening it to one dimension by hand. No
array is created on the stack here, since `m` is a pointer, and C23 requires every
compiler to support variably modified types like this one.

## The danger: the size is on the stack

A VLA is carved out of the stack frame, and the stack is small, 8 MiB by default on
Linux. An ordinary local array that large crashes the same way, but its size is
visible in the source. A VLA with a large or attacker-chosen length gets past the
compiler and overflows the stack at run time:

```c
#include <stdio.h>

int sink(int n) {
    int big[n];              /* n is enormous: this blows past the stack */
    big[0] = 1;
    big[n - 1] = 2;
    return big[0] + big[n - 1];
}

int main(int argc, char **argv) {
    (void)argv;
    int n = argc * 100000000;   /* ~400 million ints = ~1.6 GB on the stack */
    printf("%d\n", sink(n));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sink.c -o sink
$ ./sink
Segmentation fault
```

There is no warning, no error and no chance to recover. The process touches memory far
past its stack, and the kernel kills it. A negative or zero length is undefined
behaviour too. So never build a VLA from a size you have not bounded. Check it against
a sensible maximum first, and if the input could be large, do not use a VLA at all. The
module after next introduces `malloc`, which allocates from the heap, reports failure
instead of crashing, and is the right tool when a size is large or untrusted.

```tip
Because VLAs on the stack are optional, a program can ask whether it has them. If the
macro `__STDC_NO_VLA__` is defined as 1, the compiler does not support them. On this
course's GCC and Clang it is not defined, so VLAs are available.
```

## Check yourself

```quiz
id: vla-sizeof
question: "`void f(int n) { double buf[n]; ... }`. When is `sizeof buf` evaluated?"
options:
  - text: At run time, each time control reaches the declaration.
    correct: true
    why: A VLA's size depends on a runtime value, so sizeof is computed when the array is created, not during compilation.
  - text: At compile time, like every other `sizeof`.
    why: That holds for arrays of constant size, but for a VLA the size is not known until the program runs.
  - text: Never, because `sizeof` on a VLA is a compile error.
    why: sizeof on a VLA is allowed, and it yields a run-time value.
  - text: Once, the first time `f` is ever called.
    why: It is recomputed on every call, since `n` can differ each time.
explain: "A VLA's `sizeof` is the one case where `sizeof` is not a compile-time constant. It is evaluated at run time from the current length."
```

```quiz
id: vla-illegal
question: Which VLA declaration is illegal?
options:
  - text: "`static int cache[n];` with `n` a parameter"
    correct: true
    why: A VLA cannot have static storage, because its size is set when control reaches it, not before main runs.
  - text: "`int scratch[n];` as a local, with `n` a parameter"
    why: A plain local VLA sized by a runtime value is exactly the allowed case.
  - text: "`int grid[rows][cols];` as a local"
    why: A local 2D VLA with runtime bounds is allowed.
  - text: "`int tmp[2 * n + 1];` as a local"
    why: Any runtime integer expression may be the length of a local VLA.
explain: "A VLA must be an ordinary automatic variable, a local. `static`, file scope and an initializer list with values are all forbidden."
```

```quiz
id: vla-danger
question: "`unsigned n` comes from a network packet, unchecked, and you write `char buf[n];`. What is the worst that happens?"
options:
  - text: A huge `n` overruns the stack and the program crashes or is exploited.
    correct: true
    why: An unbounded VLA length is attacker-controlled stack growth, a classic denial-of-service and memory-safety bug.
  - text: Nothing, because the compiler clamps `n` to a safe maximum.
    why: There is no clamp. The length is used as given, and a large one overflows the stack.
  - text: "`n` wraps to a small value, so `buf` is always small."
    why: No wrapping happens, and a large unsigned value asks for a large allocation on the stack.
  - text: The array is silently moved to the heap.
    why: A VLA is always on the stack, and it is never moved to the heap for you.
explain: "A VLA sized by untrusted input is a security hole. Bound the length against a maximum, or allocate on the heap, which can report failure."
```

## Build it yourself

```task
id: transpose
title: Transpose a grid with runtime bounds
goal: |
  In `~/lab/arrays-and-strings/transpose`, finish `transpose()` in `transpose.c`. It
  takes a `rows` by `cols` grid `src` and writes its transpose into `dst`, which is
  `cols` by `rows`, so `dst[j][i]` is `src[i][j]`. Use variably modified parameter types
  so that the function works for any size. The starter leaves `dst` untouched.
hints:
  - "Declare the parameters as `int transpose(int rows, int cols, const int src[rows][cols], int dst[cols][rows])`, with the sizes first."
  - "Two nested loops assign `dst[j][i] = src[i][j];`."
folder: /home/learner/lab/arrays-and-strings/transpose
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/transpose
  cd /home/learner/lab/arrays-and-strings/transpose
  [ -f transpose.h ] || cat > transpose.h <<'H'
  void transpose(int rows, int cols, const int src[rows][cols], int dst[cols][rows]);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "transpose.h"
  int main(void) {
      int a[2][3] = {{1,2,3},{4,5,6}};
      int t[3][2];
      transpose(2, 3, a, t);
      for (int i = 0; i < 3; i++) printf("%d %d\n", t[i][0], t[i][1]);
      return 0;
  }
  M
  [ -f transpose.c ] || cat > transpose.c <<'C'
  #include "transpose.h"

  void transpose(int rows, int cols, const int src[rows][cols], int dst[cols][rows]) {
      (void)rows; (void)cols; (void)src; (void)dst;
      /* TODO: dst[j][i] = src[i][j] for every i, j */
  }
  C
checks:
  - name: the transpose swaps rows and columns
    run: |
      cy-test /home/learner/lab/arrays-and-strings/transpose <<'T'
      #include <cy/assert.h>
      #include "transpose.h"
      CY_TEST(swaps) {
          int a[2][3] = {{1,2,3},{4,5,6}};
          int t[3][2];
          transpose(2, 3, a, t);
          CY_ASSERT_EQ(t[0][0], 1); CY_ASSERT_EQ(t[0][1], 4);
          CY_ASSERT_EQ(t[1][0], 2); CY_ASSERT_EQ(t[2][1], 6);
          int one[1][1] = {{7}};
          int o[1][1];
          transpose(1, 1, one, o);
          CY_ASSERT_EQ(o[0][0], 7);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/transpose
  cat > transpose.c <<'C'
  #include "transpose.h"

  void transpose(int rows, int cols, const int src[rows][cols], int dst[cols][rows]) {
      for (int i = 0; i < rows; i++)
          for (int j = 0; j < cols; j++)
              dst[j][i] = src[i][j];
  }
  C
  cy-build .
```

````mistakes
The failure to fear is a crash with no diagnostic before it. This program sizes a VLA
from a value the compiler cannot bound, and the value is far too large for the stack:

```console
$ gcc -std=c23 -Wall -Wextra sink.c -o sink
$ ./sink
Segmentation fault
```

The build is clean, so nothing warns you. A VLA trusts its length completely, and the
stack has no room to spare. Bound the size before the declaration, and use the heap,
which comes two modules on, when the size is large or comes from outside the program.
In the sandbox's zsh terminal the crash reads `zsh: segmentation fault  ./sink`.
````
