---
id: generic-code
title: "Type-generic code"
summary: "Write a container once and get a typed version per element type, by generating it with a macro and dispatching with _Generic, without falling back to void pointers and losing the compiler's checks."
minutes: 18
objectives:
  - "Explain what a void-pointer container gives up, with a program that proves it"
  - "Generate a typed container for any element type with a macro that pastes names"
  - "Dispatch on argument type with _Generic and know what it can and cannot see"
sources:
  - title: "cppreference: Generic selection"
    url: https://en.cppreference.com/w/c/language/generic
  - title: "cppreference: Preprocessor replacing text macros"
    url: https://en.cppreference.com/w/c/preprocessor/replace
  - title: "Modern C, 3rd edition: Generic programming"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "The C Preprocessor: concatenation"
    url: https://gcc.gnu.org/onlinedocs/cpp/Concatenation.html
    kind: docs
    note: How ## pastes tokens, the operator the whole technique depends on.
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: A careful treatment of generic selection and its limits.
---

C has no templates and no generics. A growable array that holds `int` and one that
holds `struct packet` are, to the compiler, unrelated things, and you have three choices
for writing the container once: store everything behind `void *`, generate one
container per type with the preprocessor, or select among a few handwritten ones with
`_Generic`. The standard library's `qsort` and `bsearch` took the first road. This
lesson shows what that road costs and how the other two keep the compiler on your side.

## The void-pointer container

The first design stores elements as raw bytes and remembers how wide each is:

```c
typedef struct { void *data; size_t elem, len, cap; } vec;

static void vec_push(vec *v, const void *item) {
    if (v->len == v->cap) {
        v->cap = v->cap ? v->cap * 2 : 4;
        v->data = realloc(v->data, v->cap * v->elem);
    }
    memcpy((char *)v->data + v->len * v->elem, item, v->elem);
    v->len++;
}
```

It is one function for every type, which is its appeal. `void *` converts to and from any
object pointer with no cast and no warning, which is its weakness. A vector of packet
lengths, accidentally fed a `double`:

```c
vec lens = { .elem = sizeof(int) };
int a = 1500;
double b = 2.5;
vec_push(&lens, &a);
vec_push(&lens, &b);        /* a double where the vector holds ints */
printf("%d %d\n", ((int *)lens.data)[0], ((int *)lens.data)[1]);
```

```console
$ gcc -std=c23 -Wall -Wextra voidvec.c -o vv && ./vv
1500 0
```

It compiled with every warning on, ran without a sanitizer complaint, and printed
`0` for the second length. `memcpy` copied the first four bytes of the double 2.5 (the low
half of its representation, which is zero) into an `int` slot. Nothing is wrong by the
language's rules; everything is wrong by yours. Every call also needs the element in an
addressable variable, and every read needs a cast the compiler cannot check.

## Generate a typed container with a macro

The second design writes the container once as a macro, and instantiates it per type.
The token-pasting operator `##` joins two pieces of text into one identifier, so
`NAME##_push` becomes `int_vec_push` when `NAME` is `int_vec`:

```c
#define DEFINE_VEC(T, NAME)                                              \
    typedef struct { T *data; size_t len, cap; } NAME;                   \
                                                                         \
    static inline bool NAME##_push(NAME *v, T item) {                    \
        if (v->len == v->cap) {                                          \
            size_t cap = v->cap ? v->cap * 2 : 4;                        \
            T *grown = realloc(v->data, cap * sizeof *grown);            \
            if (!grown) return false;                                    \
            v->data = grown;                                             \
            v->cap = cap;                                                \
        }                                                                \
        v->data[v->len++] = item;                                        \
        return true;                                                     \
    }                                                                    \
                                                                         \
    static inline T NAME##_get(const NAME *v, size_t i) {                \
        return v->data[i];                                               \
    }                                                                    \
                                                                         \
    static inline void NAME##_free(NAME *v) {                            \
        free(v->data);                                                   \
        *v = (NAME){};                                                   \
    }
```

`DEFINE_VEC(int, int_vec)` expands into a real struct and three real functions, with `int`
where `T` was. The compiler sees ordinary typed code: elements are passed and returned by
value, `sizeof *grown` is the right width by construction, and no cast appears
anywhere. The type is also *distinct*, so mixing them up is an error:

```c
DEFINE_VEC(int, int_vec)
DEFINE_VEC(double, f64_vec)
/* ... */
int_vec lens = {};
f64_vec_push(&lens, 1.5);       /* a double vector's push, handed an int vector */
```

GCC:

```console
$ gcc -std=c23 -Wall -Wextra wrong.c -o w
wrong.c: In function 'main':
wrong.c:8:18: error: passing argument 1 of 'f64_vec_push' from incompatible pointer type [-Wincompatible-pointer-types]
    8 |     f64_vec_push(&lens, 1.5);       /* a double vector's push, handed an int vector */
      |                  ^~~~~
      |                  |
      |                  int_vec *
```

Clang says the same thing as a warning, in its own words (GCC 15 made the diagnostic
an error by default, Clang 21 still ranks it a warning, so build with
`-Werror=incompatible-pointer-types` to make the two compilers agree):

```console
$ clang -std=c23 -Wall -Wextra wrong.c -o w
wrong.c:8:18: warning: incompatible pointer types passing 'int_vec *' to parameter of type 'f64_vec *' [-Wincompatible-pointer-types]
    8 |     f64_vec_push(&lens, 1.5);       /* a double vector's push, handed an int vector */
      |                  ^~~~~
```

Pushing a string literal into an `int_vec` is caught too, as `-Wint-conversion`, an error under
GCC 15 and Clang 21 alike. That is the whole benefit: the mismatch the `void *` version
accepted in silence is now a diagnostic at the line that caused it.

The costs are the preprocessor's. A macro error reports at the `DEFINE_VEC` line, not
in the body; the body cannot be stepped through in a debugger as readably; every
instantiation duplicates the code; and the element type must be a single token, since
`DEFINE_VEC(unsigned char *, ...)` needs a typedef first. The macro's body belongs in a
header, which is why the functions are `static inline`: each translation unit gets its
own copy, so nothing collides at link time.

## Dispatch with _Generic

Typed containers leave one inconvenience: every call names its type, `int_vec_push` or
`f64_vec_push`. **`_Generic`** (generic selection) picks an expression by the *type* of
its first operand, at compile time:

```c
#define vec_push(v, x) _Generic((v), \
    int_vec *: int_vec_push,         \
    f64_vec *: f64_vec_push,         \
    pkt_vec *: pkt_vec_push)(v, x)

#define show(x) _Generic((x), int: "int", double: "double", const char *: "string", default: "other")
```

`vec_push(&lens, 1500)` now picks `int_vec_push` because `&lens` has type `int_vec *`; the
selection happens in the compiler, so there is no run-time cost and no table. Everything
runs together:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
lens[0]=1500 rtts[0]=0.42 log[1]=(9,1500)
int double other int
```

Look at the last line: `show("x")` reported `other`, not `string`, and `show('c')`
reported `int`. Two traps hide in how `_Generic` sees types. The controlling expression
is converted first, so a string literal `"x"` is a `char *` (it decays from `char[2]`),
which is not the `const char *` that the association asked for, and falls to `default`.
And a character constant like `'c'` has type `int` in C, not `char`. A `_Generic` that
must match strings lists both `char *` and `const char *`. What `_Generic` cannot do is
look *inside* a type: it knows `int_vec *`, never "a vector of ints". That is why the
vectors are named, and why the macro that wraps them lists each one.

```quiz
id: generic-void
question: "A `vec` stores `elem = sizeof(int)` and is handed `&b` where `double b = 2.5;`. What does the program do?"
options:
  - text: "It compiles without warning and copies the first 4 bytes of the double into an int slot, printing 0 where 2.5 was meant"
    correct: true
    why: "`void *` accepts any pointer, so nothing is checked. `memcpy` copies `elem` bytes, which is 4."
  - text: "It fails to compile: a double pointer is not an int pointer"
    why: "Both convert to `const void *` without a diagnostic, which is the weakness of this design."
  - text: "It converts 2.5 to the int 2 and stores that"
    why: "No conversion happens: `memcpy` moves raw bytes, not values."
  - text: "It is undefined behavior and crashes"
    why: "Reading 4 bytes of an 8-byte object is well defined, and the run completes."
explain: "A void-pointer container erases the element type, so the compiler cannot compare it with what you pass. The macro-generated version keeps the type and rejects the call."
```

```quiz
id: generic-trace
question: "`#define show(x) _Generic((x), int: \"int\", double: \"double\", const char *: \"string\", default: \"other\")`. What do `show('c')` and `show(\"x\")` select?"
options:
  - text: "\"int\" for 'c', and \"other\" for \"x\""
    correct: true
    why: "A character constant has type int in C. The literal \"x\" has type char *, not const char *, so only default matches."
  - text: "\"other\" for 'c' (it is a char), and \"string\" for \"x\""
    why: "There is no char association, but 'c' is an int in C, so it matches int. And \"x\" is a char *, which is not const char *."
  - text: "\"int\" for 'c', and \"string\" for \"x\""
    why: "String literals have type char *, not const char *, so the string association does not match."
  - text: "A compile error: no association for char"
    why: "'c' is an int constant, so it matches, and a default association is present anyway."
explain: "_Generic matches the exact type of the controlling expression after the usual conversions. Character constants are int in C, and string literals are char *."
```

## Write a typed ring buffer

```task
id: typed-ring
title: Finish DEFINE_RING
goal: |
  In `~/lab/advanced-c-design/ring`, `ring.h` defines `DEFINE_RING(T, NAME, CAP)`, a
  fixed-capacity FIFO ring buffer for any element type. `NAME##_push` is written; the other
  two are stubs. Implement them inside the macro:

  - `NAME##_pop(r, &out)` removes the oldest item into `*out` and returns true, or returns
    false when the ring is empty. The ring wraps: `head` advances modulo `CAP`.
  - `NAME##_peek(r)` returns a pointer to the oldest item without removing it, or
    `nullptr` when empty.

  The hidden tests instantiate it for `int` and for a struct, and wrap around the end.
hints:
  - "The oldest item is `r->items[r->head]`. Popping moves `head` to `(r->head + 1) % (CAP)` and decrements `len`."
  - "Inside a macro, end every line but the last with a backslash, and use `NAME##_pop`, not `pop`."
  - "Check `r->len == 0` first in both functions."
folder: /home/learner/lab/advanced-c-design/ring
setup: |
  @include shared/ring.sh
  prepare_ring
checks:
  - name: it builds without warnings
    run: cy-build /home/learner/lab/advanced-c-design/ring
    expect: ok
  - name: the demo pops the oldest item
    run: cy-run /home/learner/lab/advanced-c-design/ring
    expect: "popped 10, next 11, 2 left"
  - name: it works for two element types and wraps around
    run: |
      cy-test /home/learner/lab/advanced-c-design/ring <<'T'
      #include <cy/assert.h>
      #include "ring.h"
      typedef struct { int src, len; } pkt;
      DEFINE_RING(int, int_ring, 3)
      DEFINE_RING(pkt, pkt_ring, 2)
      CY_TEST(fifo_order_and_empty) {
          int_ring r = {};
          int out = -1;
          CY_ASSERT(!int_ring_pop(&r, &out));
          CY_ASSERT(int_ring_peek(&r) == NULL);
          int_ring_push(&r, 1);
          int_ring_push(&r, 2);
          CY_ASSERT_EQ(*int_ring_peek(&r), 1);
          CY_ASSERT(int_ring_pop(&r, &out));
          CY_ASSERT_EQ(out, 1);
          CY_ASSERT(int_ring_pop(&r, &out));
          CY_ASSERT_EQ(out, 2);
          CY_ASSERT(!int_ring_pop(&r, &out));
      }
      CY_TEST(wraps_past_the_end) {
          int_ring r = {};
          int out;
          for (int round = 0; round < 4; round++) {
              CY_ASSERT(int_ring_push(&r, round * 10 + 1));
              CY_ASSERT(int_ring_push(&r, round * 10 + 2));
              CY_ASSERT(int_ring_pop(&r, &out));
              CY_ASSERT_EQ(out, round * 10 + 1);
              CY_ASSERT(int_ring_pop(&r, &out));
              CY_ASSERT_EQ(out, round * 10 + 2);
          }
          for (int i = 0; i < 3; i++) CY_ASSERT(int_ring_push(&r, i));
          CY_ASSERT(!int_ring_push(&r, 99));
      }
      CY_TEST(works_for_a_struct) {
          pkt_ring r = {};
          pkt_ring_push(&r, (pkt){ 7, 64 });
          pkt_ring_push(&r, (pkt){ 9, 1500 });
          pkt p;
          CY_ASSERT(pkt_ring_pop(&r, &p));
          CY_ASSERT_EQ(p.src, 7);
          CY_ASSERT_EQ(pkt_ring_peek(&r)->len, 1500);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/advanced-c-design/ring
  cat > ring.h <<'C'
  #ifndef RING_H
  #define RING_H

  #include <stdbool.h>
  #include <stddef.h>

  /* DEFINE_RING(T, NAME, CAP) defines a fixed-capacity FIFO ring of T called NAME, plus its functions */
  #define DEFINE_RING(T, NAME, CAP)                                          \
      typedef struct { T items[CAP]; size_t head, len; } NAME;               \
                                                                             \
      static inline bool NAME##_push(NAME *r, T item) {                      \
          if (r->len == (CAP)) return false;                                 \
          r->items[(r->head + r->len) % (CAP)] = item;                       \
          r->len++;                                                          \
          return true;                                                       \
      }                                                                      \
                                                                             \
      static inline bool NAME##_pop(NAME *r, T *out) {                       \
          if (r->len == 0) return false;                                     \
          *out = r->items[r->head];                                          \
          r->head = (r->head + 1) % (CAP);                                   \
          r->len--;                                                          \
          return true;                                                       \
      }                                                                      \
                                                                             \
      static inline const T *NAME##_peek(const NAME *r) {                    \
          return r->len ? &r->items[r->head] : nullptr;                      \
      }

  #endif
  C
  cy-run .
```

````mistakes
The macro mistake everyone makes once is a missing backslash. One line of the macro body
loses its `\`, and the preprocessor ends the macro there, so the rest of the body is read
as ordinary code at file scope. GCC:

```console
$ gcc -std=c23 -Wall -Wextra oops.c -o oops
oops.c:10:10: error: expected '=', ',', ';', 'asm' or '__attribute__' before '->' token
   10 |         r->len++;                                                \
      |          ^~
oops.c:11:9: error: expected identifier or '(' before 'return'
```

Clang reads the same broken text and guesses a different story:

```console
$ clang -std=c23 -Wall -Wextra oops.c -o oops
oops.c:10:9: error: unknown type name 'r'
   10 |         r->len++;                                                \
      |         ^
```

Both point at the line *after* the missing backslash, which is the one that looks right.
Look one line up. It is also why a macro-generated container is best kept short, with
its real logic in small non-generic helpers the macro calls.
````
