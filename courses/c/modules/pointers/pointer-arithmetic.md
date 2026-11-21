---
id: pointer-arithmetic
title: Pointer arithmetic
summary: Move a pointer by whole elements, measure the distance between two pointers, and learn the one-past-the-end rule that makes a loop legal and dereferencing past it undefined.
minutes: 16
objectives:
  - Advance a pointer by elements and know it moves by sizeof the pointed-to type
  - Subtract two pointers into the same block to get an element count
  - State the one-past-the-end rule and what undefined behaviour breaks it
sources:
  - title: "cppreference: Additive operators"
    url: https://en.cppreference.com/w/c/language/operator_arithmetic
  - title: "cppreference: Array declaration"
    url: https://en.cppreference.com/w/c/language/array
  - title: "N3220 (C23 working draft): Additive operators"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "SEI CERT C: EXP08-C, ensure pointer arithmetic is used correctly"
    url: https://wiki.sei.cmu.edu/confluence/display/c/EXP08-C.+Ensure+that+pointer+arithmetic+is+used+correctly
    kind: article
    note: The rules for adding to and subtracting pointers, with the traps named.
---

A pointer is a number, but adding to it does not do what adding to a plain number
does. `p + 1` on an `int *` moves one `int` ahead, which is four bytes, not one. C
scales pointer arithmetic by the size of the pointed-to type, so that stepping through
a run of objects is natural, with `p`, `p + 1` and `p + 2` each landing on the next whole
object. This lesson covers that scaling, the distance between two pointers, and the one
rule for how far you may go, which is one past the end and not a byte further for a
read.

A run of objects of the same type is an *array*, which gets its own module next. Here a
small local array appears only to give pointer arithmetic several adjacent objects to
step across, and everything about arrays themselves waits for [[arrays-and-strings]].

## Adding to a pointer moves it by whole elements

Lay four `int`s next to each other and point at the first. Adding `n` to the pointer
moves it `n` elements, which the compiler turns into `n * sizeof(int)` bytes:

```text
             window[0]     window[1]     window[2]     window[3]
            +-----------+-----------+-----------+-----------+
int cells:  |    10     |    20     |    30     |    40     |
            +-----------+-----------+-----------+-----------+
            ^           ^           ^           ^
            p           p+1         p+2         p+3
            (each step is sizeof(int) = 4 bytes)
```

```c
#include <stdio.h>

int main(void) {
    int window[4] = {10, 20, 30, 40};  // an array, only to show the steps; arrays are module 5
    int *p = &window[0];

    printf("*p       = %d\n", *p);
    printf("*(p + 1) = %d\n", *(p + 1));
    printf("*(p + 3) = %d\n", *(p + 3));

    int *q = p + 2;
    printf("q - p    = %td elements\n", q - p);
    printf("one step = %td bytes\n", (char*)(p + 1) - (char*)p);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
*p       = 10
*(p + 1) = 20
*(p + 3) = 40
q - p    = 2 elements
one step = 4 bytes
```

`*(p + 1)` is `20`, because `p + 1` points at the second `int` and `*` reads it. The
two measurements at the end show both sides of the scaling. Subtracting two `int *`
pointers, `q - p`, gives `2`, a count of elements between them, not of bytes. Its type
is `ptrdiff_t`, the signed type for a pointer difference, which prints with `%td`. To
see the byte step, cast both pointers to `char *` first, since a `char` is one byte, and
the difference is `4`. So an `int *` and a `char *` to the same place hold the same
address but count in different units.

## One past the end, and not a byte further

How far may a pointer go? C's rule is precise. Within a block of `n` elements, you may
form and compare pointers from the first element up to one past the last element. That
one-past-the-end pointer is a legal value, so you can hold it, compare it and subtract
with it. You may not dereference it, because there is no object there. This rule is what
makes the standard loop idiom work:

```c
#include <stdio.h>

int main(void) {
    int buf[3] = {1, 2, 3};
    int *begin = buf;
    int *end   = buf + 3;          // one past the end: legal to form and compare

    int sum = 0;
    for (int *it = begin; it != end; it++)
        sum += *it;

    printf("sum over %td elements = %d\n", end - begin, sum);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
sum over 3 elements = 6
```

`end` is `buf + 3`, one past the last `int`. The loop walks `it` from `begin` and stops
as soon as `it` equals `end`, so it dereferences `buf[0]`, `buf[1]` and `buf[2]` and
never `*end`. Forming `end` is fine, because the loop never reads through it. Go one
element further, to `buf + 4`, or dereference `end` itself, and you have undefined
behaviour. That is a read of memory the object does not own, the standard promises
nothing, and the program may print garbage, crash, or appear to work until it does not.

GCC can sometimes see a constant overstep and warn, but only with optimization on, and
it cannot catch every case:

```console
$ gcc -std=c23 -O2 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:5: warning: array subscript 5 is above array bounds of 'int[3]' [-Warray-bounds=]
    5 |     printf("%d\n", *(buf + 5));
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~
main.c:4:9: note: while referencing 'buf'
    4 |     int buf[3] = {1, 2, 3};
      |         ^~~
```

`-Warray-bounds` fired here because the index was a constant the optimizer could track.
The same build at `-O0` prints no warning, and Clang prints none at either level. When
the index comes from input, no compiler warns, and the bug is yours to avoid. The rule
is simple to state. A pointer may rest one past the end, but it may only be read while
it is inside the block.

## Check yourself

```quiz
id: scaled-step
question: "`p` is an `int *` holding address `0x1000`. On this machine, what address is `p + 2`?"
options:
  - text: "`0x1008`, because each step is `sizeof(int)` = 4 bytes."
    correct: true
    why: Pointer addition scales by the pointed-to type, so `+ 2` adds 8 bytes to an `int *`.
  - text: "`0x1002`, two bytes along."
    why: Pointer arithmetic counts elements, not bytes, and two `int`s are 8 bytes.
  - text: "`0x1004`, one `int` along."
    why: That is `p + 1`. `p + 2` advances by two `int`s, 8 bytes.
  - text: It is undefined without knowing the array length.
    why: The address computation is defined. Only dereferencing out of bounds would be undefined.
explain: "`p + n` moves `n * sizeof(*p)` bytes. For an `int *`, `p + 2` is 8 bytes past `p`."
```

```quiz
id: trace-one-past
question: "`int a[3] = {5,6,7}; int *e = a + 3; printf(\"%d\\n\", *e);`. What is the result?"
options:
  - text: 'It is undefined behaviour, because `a + 3` is one past the end and must not be dereferenced.'
    correct: true
    why: Forming `a + 3` is legal, but reading `*e` touches memory no object owns.
  - text: "7, the last element."
    why: "`a + 3` is past the last element, and `a + 2` is the `7`."
  - text: "0, because memory past the array is zeroed."
    why: There is no such guarantee. The read is undefined, so it has no defined value.
  - text: The program always crashes here.
    why: Undefined behaviour may crash, may print garbage, or may seem to work. Nothing is promised.
explain: A one-past-the-end pointer is valid to hold and compare but never to dereference. `*e` is undefined.
```

```quiz
id: pointer-difference
question: "For `int *lo` and `int *hi` into the same array with `hi = lo + 4`, what is `hi - lo`?"
options:
  - text: "4, an element count of type `ptrdiff_t`."
    correct: true
    why: Subtracting two pointers into one block yields the number of elements between them.
  - text: "16, the number of bytes."
    why: Subtraction counts elements, not bytes. Cast to `char *` first to count bytes.
  - text: "It is undefined because you cannot subtract pointers."
    why: Subtracting two pointers into the same array is defined and gives an element count.
  - text: "A `size_t`, which is unsigned."
    why: A pointer difference is signed, and its type is `ptrdiff_t`.
explain: "`hi - lo` is `4` elements, typed `ptrdiff_t`. For bytes, subtract `char *` casts of each."
```

## Build it yourself

```task
id: walk-and-sum
title: Walk a pointer across a block
goal: |
  In `~/lab/pointers/walk`, write `main.c` with `int window[4] = {10, 20, 30, 40};`.
  Using a pointer and pointer arithmetic (not `window[i]` indexing), walk from the first
  element to one past the last, summing as you go, and also read the third element
  through the pointer. Print exactly:

  ```
  sum = 100
  third = 30
  ```
hints:
  - "`int *p = window;` points at the first element, and `p + 4` is one past the last."
  - "Loop `for (int *it = p; it != p + 4; it++) sum += *it;`, and `*(p + 2)` is the third."
folder: /home/learner/lab/pointers/walk
setup: |
  mkdir -p /home/learner/lab/pointers/walk
  [ -f /home/learner/lab/pointers/walk/main.c ] && exit 0
  cat > /home/learner/lab/pointers/walk/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int window[4] = {10, 20, 30, 40};
      printf("sum = 0\n");
      printf("third = 0\n");
      return 0;
  }
  C
checks:
  - name: the pointer walk sums the block and reads the third element
    run: cy-run /home/learner/lab/pointers/walk
    expect: |-
      sum = 100
      third = 30
solution: |
  cd /home/learner/lab/pointers/walk
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int window[4] = {10, 20, 30, 40};
      int *p = window;
      int sum = 0;
      for (int *it = p; it != p + 4; it++)
          sum += *it;
      printf("sum = %d\n", sum);
      printf("third = %d\n", *(p + 2));
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The arithmetic C allows on pointers is narrow, and asking for more is an error. You can
add an integer to a pointer and subtract two pointers, but you cannot add two pointers,
which has no meaning:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:16: error: invalid operands to binary + (have 'int *' and 'int *')
    5 |     int *r = p + q;
      |                ^
```

Clang rejects it just as firmly, naming the operand types:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:5:16: error: invalid operands to binary expression ('int *' and 'int *')
    5 |     int *r = p + q;
      |              ~ ^ ~
1 error generated.
```

An address plus an address would point at no object in particular, so the language
forbids it. The operations that are defined, pointer plus integer and pointer minus
pointer, are the two you use, one to move along a block and the other to measure how far
you have moved.
````
