---
id: decay-and-sizeof
title: Decay and the sizeof traps
summary: An array name turns into a pointer to its first element in almost every expression, which is why a function cannot see an array's size and why sizeof means two different things.
minutes: 16
objectives:
  - Explain array-to-pointer decay and name the three places it does not happen
  - Predict what sizeof gives for an array versus a decayed pointer
  - Pass an array to a function with an explicit length, since the size does not travel
sources:
  - title: "cppreference: Array to pointer conversion"
    url: https://en.cppreference.com/w/c/language/array
  - title: "Modern C, 3rd edition: Pointers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "The C standard (N3220 draft)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "SEI CERT C: ARR01-C, Do not apply sizeof to a pointer when taking the size of an array"
    url: https://wiki.sei.cmu.edu/confluence/display/c/ARR01-C.+Do+not+apply+the+sizeof+operator+to+a+pointer+when+taking+the+size+of+an+array
    kind: reference
    note: The rule this lesson is built to keep, with the real-world bugs it prevents.
---

The previous lesson used `sizeof array / sizeof array[0]` to count elements, and said
it works only for a real array. The reason is what makes C arrays feel slippery. In
almost every expression, an array's name is not the array. It becomes a pointer to the
array's first element, without any sign in the code. This is *array-to-pointer decay*,
and once you see where it happens and where it does not, a whole family of bugs stops
being mysterious.

## Indexing is pointer arithmetic

When you write `ring[2]`, the name `ring` decays to a pointer to `ring[0]`, and the
index is added to it. `ring[i]` is defined as `*(ring + i)`, which is why all of these
name the same element:

```c
#include <stdio.h>

int main(void) {
    int ring[4] = {10, 20, 30, 40};
    int *p = ring;            /* the array name decays to &ring[0] */

    printf("ring[2]    = %d\n", ring[2]);
    printf("*(ring+2)  = %d\n", *(ring + 2));
    printf("p[2]       = %d\n", p[2]);
    printf("2[ring]    = %d\n", 2[ring]);   /* legal, and the same thing */
    printf("&ring[0]==p? %d\n", &ring[0] == p);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra decay.c -o decay
$ ./decay
ring[2]    = 30
*(ring+2)  = 30
p[2]       = 30
2[ring]    = 30
&ring[0]==p? 1
```

`int *p = ring;` needs no `&`, because the array decayed to the address of its first
element, which is what `p` wants. And because `ring[2]` is `*(ring + 2)`, and addition
does not care about order, `2[ring]` is `*(2 + ring)`, the same element. Nobody writes
`2[ring]` on purpose, but it shows that indexing is pointer arithmetic written another
way.

## Where decay does not happen

An array name decays everywhere except in four places, and these are the ones to
memorize:

- as the operand of `sizeof`, which measures the whole array,
- as the operand of `typeof` in C23, which gives the array type,
- as the operand of `&`, which yields a pointer to the array, not to its first element,
- as a string literal that initializes a `char` array, which the lesson after next
  covers.

The `&` case is worth seeing, because the two pointers look identical but step by
different amounts. `frame` decays to `int *`, so `frame + 1` moves by one `int`, while
`&frame` is a pointer to the whole `int[4]`, so `&frame + 1` moves by the whole
array:

```c
#include <stdio.h>

int main(void) {
    int frame[4] = {0};
    /* frame decays here (to int*); &frame does not (it is int(*)[4]) */
    printf("frame       + 1 advances %zu bytes\n",
           (size_t)((char *)(frame + 1) - (char *)frame));
    printf("&frame      + 1 advances %zu bytes\n",
           (size_t)((char *)(&frame + 1) - (char *)&frame));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra addrof.c -o addrof
$ ./addrof
frame       + 1 advances 4 bytes
&frame      + 1 advances 16 bytes
```

The steps are four bytes and sixteen. `frame + 1` is the next element, and
`&frame + 1` is the next array. The two pointers start at the same byte but step by
different amounts.

## The sizeof trap, across a function call

Now the bug this all leads to. Inside the function that owns an array, `sizeof` sees
the array. Pass that array to another function, and the parameter is a pointer, because
a function parameter written as `int p[]` is adjusted to `int *p`. So `sizeof` there
measures the pointer, eight bytes, not the data:

```c
#include <stdio.h>

void print_count(int packet[]) {
    /* here packet is a pointer, not an array */
    printf("inside:  sizeof packet = %zu\n", sizeof packet);
    printf("inside:  sizeof packet[0] = %zu\n", sizeof packet[0]);
}

int main(void) {
    int packet[6] = {0};
    printf("outside: sizeof packet = %zu\n", sizeof packet);
    printf("outside: elements = %zu\n", sizeof packet / sizeof packet[0]);
    print_count(packet);
    return 0;
}
```

GCC sees straight through it and warns before the program ever runs:

```console
$ gcc -std=c23 -Wall -Wextra trap.c -o trap
trap.c: In function 'print_count':
trap.c:5:53: warning: 'sizeof' on array function parameter 'packet' will return size of 'int *' [-Wsizeof-array-argument]
    5 |     printf("inside:  sizeof packet = %zu\n", sizeof packet);
      |                                                     ^~~~~~
trap.c:3:22: note: declared here
    3 | void print_count(int packet[]) {
      |                  ~~~~^~~~~~~~
$ ./trap
outside: sizeof packet = 24
outside: elements = 6
inside:  sizeof packet = 8
inside:  sizeof packet[0] = 4
```

Outside, `sizeof packet` is 24, six 4-byte ints. Inside, it is 8, the size of a
pointer on 64-bit Linux, and `sizeof packet / sizeof packet[0]` would compute 2, not 6.
Clang names the same flag with different wording:

```console
$ clang -std=c23 -Wall -Wextra trap.c -o trap
trap.c:5:53: warning: sizeof on array function parameter will return size of 'int *' instead of 'int[]' [-Wsizeof-array-argument]
    5 |     printf("inside:  sizeof packet = %zu\n", sizeof packet);
      |                                                     ^
trap.c:3:22: note: declared here
    3 | void print_count(int packet[]) {
      |                      ^
1 warning generated.
```

The fix is the one every C API uses. When a function takes an array, it takes the
length too, as a separate `size_t` parameter. The size does not travel with the
pointer, so you carry it yourself.

## Check yourself

```quiz
id: sizeof-param
question: "A function is `void f(int a[10])` on a machine with 8-byte pointers. What is `sizeof a` inside `f`?"
options:
  - text: "8, because the parameter is a pointer."
    correct: true
    why: An array parameter is adjusted to a pointer, so sizeof measures the pointer, even with a 10 written in the brackets.
  - text: "40, the size of ten ints."
    why: The `[10]` is ignored for a parameter, which is adjusted to `int *`, so sizeof is the pointer size.
  - text: "10, the element count."
    why: sizeof yields a size in bytes, not a count, and here it is the pointer's size.
  - text: It is a compile error.
    why: It compiles. GCC and Clang warn with -Wsizeof-array-argument, but it is legal.
explain: A parameter declared `int a[10]` is adjusted to `int *a`. The size never travels with the pointer, so pass the length separately.
```

```quiz
id: decay-sites
question: In which expression does the array `int v[8];` NOT decay to a pointer?
options:
  - text: "`sizeof v`"
    correct: true
    why: sizeof is one of the contexts where the array keeps its array type, so this measures all 32 bytes.
  - text: "`v + 1`"
    why: Arithmetic decays the array to a pointer to its first element, then adds one.
  - text: "`printf(\"%p\", (void *)v)`"
    why: Passing v as an argument decays it to a pointer.
  - text: "`int *p = v;`"
    why: Initializing a pointer from the array decays it to the address of v[0].
explain: "Arrays keep their type only under sizeof, typeof and &, and as a string literal initializer. Everywhere else they decay."
```

```quiz
id: elements-trace
question: "`double s[5];` What does `sizeof s / sizeof s[0]` evaluate to, where a double is 8 bytes?"
options:
  - text: "5"
    correct: true
    why: 40 total bytes divided by 8 bytes per element is 5, the element count.
  - text: "40"
    why: That is `sizeof s` alone, in bytes, and dividing by the element size gives the count.
  - text: "8"
    why: That is the size of one double, `sizeof s[0]`.
  - text: "1"
    why: "The two operands differ, because the whole array is 40 bytes and one element is 8."
explain: "`sizeof s / sizeof s[0]` is the count only while `s` is a real array. Through a function parameter it would be the pointer's size over the element's size."
```

## Build it yourself

```task
id: explicit-length
title: Count with the length the caller passes
goal: |
  In `~/lab/arrays-and-strings/above`, finish `count_above()` in `count.c` so it
  returns how many of the first `n` elements of `data` are strictly greater than
  `threshold`. The starter tries to work out the length itself with `sizeof`, which
  measures the pointer instead of the array. Use the `n` the caller passed.
hints:
  - "`sizeof data` inside the function is the size of a pointer, 8 here, instead of the array's size. Delete that line."
  - "Loop `for (size_t i = 0; i < n; i++)` and count `data[i] > threshold`."
folder: /home/learner/lab/arrays-and-strings/above
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/above
  cd /home/learner/lab/arrays-and-strings/above
  [ -f count.h ] || cat > count.h <<'H'
  #include <stddef.h>
  size_t count_above(const int *data, size_t n, int threshold);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "count.h"
  int main(void) {
      int v[6] = {3, 9, 1, 12, 7, 20};
      printf("%zu\n", count_above(v, 6, 8));
      return 0;
  }
  M
  [ -f count.c ] || cat > count.c <<'C'
  #include "count.h"

  size_t count_above(const int *data, size_t n, int threshold) {
      (void)n;
      size_t len = sizeof data / sizeof data[0];   /* wrong: sizeof a pointer */
      size_t hits = 0;
      for (size_t i = 0; i < len; i++)
          if (data[i] > threshold) hits++;
      return hits;
  }
  C
checks:
  - name: counts the elements above the threshold using n
    run: |
      cy-test /home/learner/lab/arrays-and-strings/above <<'T'
      #include <cy/assert.h>
      #include "count.h"
      CY_TEST(counts) {
          int v[6] = {3, 9, 1, 12, 7, 20};
          CY_ASSERT_EQ(count_above(v, 6, 8), 3);
          CY_ASSERT_EQ(count_above(v, 6, 100), 0);
          CY_ASSERT_EQ(count_above(v, 3, 0), 3);
          int one[1] = {5};
          CY_ASSERT_EQ(count_above(one, 1, 5), 0);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/above
  cat > count.c <<'C'
  #include "count.h"

  size_t count_above(const int *data, size_t n, int threshold) {
      size_t hits = 0;
      for (size_t i = 0; i < n; i++)
          if (data[i] > threshold) hits++;
      return hits;
  }
  C
  cy-build .
```

````mistakes
The trap in the task is worth seeing on its own. This program means to average an
array, but `avg` takes the array as a parameter, so `sizeof v` inside is the size of a
pointer:

```console
$ gcc -std=c23 -Wall -Wextra avg.c -o avg
avg.c: In function 'avg':
avg.c:4:26: warning: 'sizeof' on array function parameter 'v' will return size of 'int *' [-Wsizeof-array-argument]
    4 |     int n = (int)(sizeof v / sizeof v[0]);
      |                          ^
avg.c:3:16: note: declared here
    3 | double avg(int v[]) {
      |            ~~~~^~~
```

On 64-bit Linux the function would divide 8 by 4 and average only the first two
elements, however long the array is. The caller knows the length, so make it an
argument, and the bug cannot happen.
````
