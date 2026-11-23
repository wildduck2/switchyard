---
id: multidimensional
title: Multidimensional arrays
summary: Lay out a two-dimensional array as contiguous rows, index it as [row][col], and pass it to a function that keeps every dimension but the first.
minutes: 15
objectives:
  - Declare and index a two-dimensional array and know its row-major memory order
  - Pass a 2D array to a function, keeping the column count in the parameter type
  - Tell a 2D array apart from an array of pointers
sources:
  - title: "cppreference: Array declaration"
    url: https://en.cppreference.com/w/c/language/array
  - title: "Modern C, 3rd edition: Pointers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "The C standard (N3220 draft)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Beej's Guide to C: Multidimensional Arrays"
    url: https://beej.us/guide/bgc/html/split/arrays.html#multidimensional-arrays
    kind: guide
    note: Short worked examples of declaring and walking a grid.
---

A *two-dimensional array* in C is not a grid of separate rows held together by some
hidden structure. It is one flat run of elements, with the rows laid end to end in
memory, and the `[row][col]` syntax is arithmetic over that run. Picture a pixel grid,
a game board or a matrix, and you have the right image, as long as you remember that
the bytes are a single straight line. This lesson lays out that line and shows how to
pass it to a function.

## Declaring and indexing a grid

Add a second pair of brackets. `int grid[3][4]` is three rows of four columns, and the
inner braces in the initializer are the rows:

```c
#include <stdio.h>

int main(void) {
    /* a 3-row, 4-column grid of pixel brightness */
    int grid[3][4] = {
        {0,  1,  2,  3},
        {10, 11, 12, 13},
        {20, 21, 22, 23},
    };

    printf("grid[1][2] = %d\n", grid[1][2]);
    printf("sizeof grid       = %zu\n", sizeof grid);
    printf("sizeof grid[0]    = %zu\n", sizeof grid[0]);
    printf("sizeof grid[0][0] = %zu\n", sizeof grid[0][0]);

    /* the bytes are contiguous, row after row */
    int *flat = &grid[0][0];
    printf("flat order:");
    for (int i = 0; i < 12; i++) printf(" %d", flat[i]);
    printf("\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra grid.c -o grid
$ ./grid
grid[1][2] = 12
sizeof grid       = 48
sizeof grid[0]    = 16
sizeof grid[0][0] = 4
flat order: 0 1 2 3 10 11 12 13 20 21 22 23
```

Read the sizes from the bottom up. `grid[0][0]` is one `int`, 4 bytes. `grid[0]` is a
whole row, an `int[4]`, 16 bytes. `grid` is three of those rows, 48 bytes. The `flat`
line shows the layout. Walking `&grid[0][0]` as a plain run of 12 ints gives the rows
back to back, `0 1 2 3`, then `10 11 12 13`, then `20 21 22 23`. This order, with the
rightmost index changing fastest, is called *row-major*. Every compiler reads the grid
this way, but the standard's strict wording treats stepping a pointer from `grid[0]`
into the next row as out of bounds, so use this walk to look at the layout, not as a
way to index a grid in real code.

That layout is why `grid[r][c]` is the element at offset `r * 4 + c` from the start.
Skip `r` full rows of 4, then `c` columns. The column count, 4, is built into the
address arithmetic:

```text
grid[3][4] in memory, one straight line of 12 ints:

 row 0            row 1              row 2
[ 0  1  2  3 ][ 10 11 12 13 ][ 20 21 22 23 ]
  0  1  2  3    4  5  6  7     8  9 10 11     <- flat index
                       ^
          grid[1][2] = flat[1*4 + 2] = flat[6] = 12
```

## Passing a grid to a function

Because the column count is part of the address arithmetic, a function that receives
a 2D array must know it. The first dimension decays away, since the array becomes a
pointer to a row, but every later dimension stays in the parameter type:

```c
#include <stdio.h>

/* the parameter keeps every dimension but the first: the compiler needs the
   column count to find [row][col] */
int trace(int rows, int m[][4]) {
    int sum = 0;
    for (int r = 0; r < rows; r++) sum += m[r][r];  /* only valid for r < 4 */
    return sum;
}

int main(void) {
    int grid[3][4] = {
        {1, 0, 0, 0},
        {0, 5, 0, 0},
        {0, 0, 9, 0},
    };
    printf("diagonal sum = %d\n", trace(3, grid));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra trace.c -o trace
$ ./trace
diagonal sum = 15
```

`int m[][4]` means "a pointer to rows of four ints". You may leave the first dimension
empty because it decays, but never the second, because without the `4` the compiler
cannot turn `m[r][c]` into an offset. The type `int m[][4]` is `int (*m)[4]`, a pointer
to an array of four ints, which the lesson on reading declarations takes apart.

## A grid is not an array of pointers

The most common confusion is to write `int **` for a 2D array. They are different
objects. `int grid[3][4]` is 48 bytes of ints in a line, while `int **` is a pointer to
pointers, where each inner pointer is a separate address that could point anywhere.
Passing one where the other is wanted does not compile cleanly, and the two compilers
disagree on how firmly to stop you:

```c
#include <stdio.h>

int first(int **m) {        /* wrong: a 2D array is not a pointer-to-pointer */
    return m[0][0];
}

int main(void) {
    int grid[2][2] = {{1, 2}, {3, 4}};
    printf("%d\n", first(grid));
    return 0;
}
```

GCC has made this an error since version 14, and it refuses to build:

```console
$ gcc -std=c23 -Wall -Wextra ptrs.c -o ptrs
ptrs.c: In function 'main':
ptrs.c:9:26: error: passing argument 1 of 'first' from incompatible pointer type [-Wincompatible-pointer-types]
    9 |     printf("%d\n", first(grid));
      |                          ^~~~
      |                          |
      |                          int (*)[2]
ptrs.c:3:17: note: expected 'int **' but argument is of type 'int (*)[2]'
    3 | int first(int **m) {        /* wrong: a 2D array is not a pointer-to-pointer */
      |           ~~~~~~^
```

Clang accepts it with only a warning, so the same code builds on one compiler and not
the other:

```console
$ clang -std=c23 -Wall -Wextra ptrs.c -o ptrs
ptrs.c:9:26: warning: incompatible pointer types passing 'int[2][2]' to parameter of type 'int **' [-Wincompatible-pointer-types]
    9 |     printf("%d\n", first(grid));
      |                          ^~~~
ptrs.c:3:17: note: passing argument to parameter 'm' here
    3 | int first(int **m) {        /* wrong: a 2D array is not a pointer-to-pointer */
      |                 ^
1 warning generated.
```

GCC is right to reject it. `first` would read `grid`'s first 8 bytes, two ints, as if
they were a pointer, and follow that meaningless address. The note names the real type,
`int (*)[2]`, a pointer to a row of two. That is what a 2D array decays to, and that is
what the parameter should say.

## Check yourself

```quiz
id: row-major-trace
question: "`int a[2][3] = {{1,2,3},{4,5,6}};` In row-major order, how many ints from the start of `a` does `a[1][1]` sit?"
options:
  - text: "4"
    correct: true
    why: Row 0 takes the first 3 ints, and column 1 of row 1 is one more, so the offset is 1 * 3 + 1, which is 4.
  - text: "3"
    why: That is the offset of a[1][0], the first element of the second row.
  - text: "5"
    why: That is the offset of a[1][2], the last element.
  - text: It depends on the compiler.
    why: Row-major layout is fixed by the language, so every compiler places a[1][1] at the same offset.
explain: "A 2D array is stored row by row, so `a[r][c]` sits `r * 3 + c` ints from the start, and `a[1][1]` is at 4. Its value is 5."
```

```quiz
id: param-dims
question: Which parameter correctly receives an `int grid[5][8]`?
options:
  - text: "`int m[][8]`"
    correct: true
    why: The first dimension may be omitted, but the column count 8 must stay so that m[r][c] can be addressed.
  - text: "`int m[][]`"
    why: Only the first dimension may be empty, because without the column count the compiler cannot index it.
  - text: "`int **m`"
    why: A 2D array is contiguous ints, not a pointer to pointers, so this is the wrong type.
  - text: "`int m[5][]`"
    why: It is the last dimension that must be given, not the first, so this omits the wrong one.
explain: "A 2D array decays to a pointer to its first row, `int (*)[8]`, so the column count stays in the parameter and the row count may go."
```

```quiz
id: grid-sizeof
question: "`char board[8][8];` What is `sizeof board`?"
options:
  - text: "64"
    correct: true
    why: 8 rows times 8 columns of 1-byte chars is 64 contiguous bytes.
  - text: "8"
    why: That is `sizeof board[0]`, one row of eight chars.
  - text: "16"
    why: The dimensions multiply instead of adding, and 8 by 8 is 64.
  - text: "1"
    why: That is `sizeof board[0][0]`, a single char.
explain: "A 2D array's size is rows times columns times the element size, so 8 * 8 * 1 is 64 bytes, laid out contiguously."
```

## Build it yourself

```task
id: row-sums
title: Sum each row of a grid
goal: |
  In `~/lab/arrays-and-strings/grid`, finish `row_sum()` in `grid.c`. It takes a grid
  of `COLS` columns, which `grid.h` defines as 4, and returns the sum of row `r`. The
  parameter keeps the column count so that the grid can be indexed. The starter returns
  0.
hints:
  - "Declare the parameter `int m[][COLS]` so each row has `COLS` ints."
  - "Add `m[r][0]` through `m[r][COLS-1]` in a loop over the columns."
folder: /home/learner/lab/arrays-and-strings/grid
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/grid
  cd /home/learner/lab/arrays-and-strings/grid
  [ -f grid.h ] || cat > grid.h <<'H'
  #define COLS 4
  int row_sum(int m[][COLS], int r);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "grid.h"
  int main(void) {
      int g[3][COLS] = {{1,2,3,4},{10,20,30,40},{0,0,0,0}};
      printf("%d %d\n", row_sum(g, 0), row_sum(g, 1));
      return 0;
  }
  M
  [ -f grid.c ] || cat > grid.c <<'C'
  #include "grid.h"

  int row_sum(int m[][COLS], int r) {
      (void)m; (void)r;
      return 0;   /* TODO: add the COLS entries of row r */
  }
  C
checks:
  - name: each row's sum is right
    run: |
      cy-test /home/learner/lab/arrays-and-strings/grid <<'T'
      #include <cy/assert.h>
      #include "grid.h"
      CY_TEST(sums) {
          int g[3][COLS] = {{1,2,3,4},{10,20,30,40},{-1,1,-1,1}};
          CY_ASSERT_EQ(row_sum(g, 0), 10);
          CY_ASSERT_EQ(row_sum(g, 1), 100);
          CY_ASSERT_EQ(row_sum(g, 2), 0);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/grid
  cat > grid.c <<'C'
  #include "grid.h"

  int row_sum(int m[][COLS], int r) {
      int sum = 0;
      for (int c = 0; c < COLS; c++) sum += m[r][c];
      return sum;
  }
  C
  cy-build .
```

````mistakes
Leaving out the column count, in the hope that the compiler works it out, fails at
the declaration, because an incomplete element type has no size to step by:

```console
$ gcc -std=c23 -Wall -Wextra nocol.c -o nocol
nocol.c:3:17: error: array type has incomplete element type 'int[]'
    3 | int row_sum(int m[][], int r) {
      |                 ^
nocol.c:3:17: note: declaration of 'm' as multidimensional array must have bounds for all dimensions except the first
```

The note says it plainly. Only the first dimension may be empty, and everything to its
right is part of how `m[r][c]` is addressed, so it has to be there.
````
