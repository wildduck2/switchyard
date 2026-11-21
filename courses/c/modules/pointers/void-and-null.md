---
id: void-and-null
title: void pointers and null
summary: Carry any object's address in a void pointer and recover its type, and use nullptr for a pointer that points at nothing, checked before you ever dereference it.
minutes: 15
objectives:
  - Store any object pointer in a void * and convert it back to the right type
  - Explain why a void * cannot be dereferenced without a cast
  - Represent "no object" with nullptr and guard a dereference against it
sources:
  - title: "cppreference: Pointer declaration"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "cppreference: nullptr and nullptr_t"
    url: https://en.cppreference.com/w/c/types/nullptr_t
  - title: "N3220 (C23 working draft): Pointers"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Effective C, 2nd edition (Robert Seacord)"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Chapter 2 on objects and pointers, including the role of the null pointer.
---

Two special pointers complete the model. The first is a pointer with no type attached
to its target, `void *`, the address of something whose kind the compiler is not told.
It is how C writes code that works on any object, such as a generic copy routine, a
callback's opaque argument or the return value of an allocator. The second is a pointer
that points at nothing at all, the *null pointer*, which C23 spells `nullptr`. Every
pointer you hold is one of three things, a valid address, a one-past-the-end marker or
null, and checking for null before you dereference is a daily habit. This lesson covers
both.

## void * holds any address, and forgets the type

Any object pointer converts to `void *` and back with no cast, because a `void *` is
an address whose type is unknown. That makes it the generic currency of C interfaces,
since a function can take a `void *` and hand it back later without ever knowing what it
points at:

```c
#include <stdio.h>

int main(void) {
    int   count = 42;
    void *generic = &count;          // any object pointer converts to void *, no cast

    int *back = generic;             // and back again
    printf("*back = %d\n", *back);

    int *maybe = nullptr;            // C23 keyword for the null pointer
    if (maybe == nullptr)
        printf("maybe points at nothing\n");

    printf("void* is %d bytes\n", (int)sizeof(void *));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
*back = 42
maybe points at nothing
void* is 8 bytes
```

`generic` took the address of an `int` with no cast, and `back` recovered it as an
`int *`, also with no cast. The conversion is implicit and lossless in both directions.
The address is unchanged, and only the type travels with it or is set aside. With that
freedom comes responsibility. A `void *` does not remember that it once pointed at an
`int`, so if you convert it back to the wrong type and dereference, C does not warn you,
and the program misreads the bytes.

## Why you cannot dereference a void *

Because a `void *` has no target type, `*` on it cannot know how many bytes to read or
how to interpret them, so the language forbids it. You must first convert to a concrete
pointer type:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:20: warning: dereferencing 'void *' pointer
    5 |     printf("%d\n", *p);
      |                    ^~
main.c:5:20: error: invalid use of void expression
```

Clang rejects it with the ISO rule spelled out:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:5:20: warning: ISO C does not allow indirection on operand of type 'void *' [-Wvoid-ptr-dereference]
    5 |     printf("%d\n", *p);
      |                    ^~
main.c:5:20: error: argument type 'void' is incomplete
1 warning and 1 error generated.
```

The fix is to say what is there. `*(int *)p` converts the `void *` to an `int *` and then
dereferences, and the cast supplies the type the `void *` lost. Get that type wrong and
the cast is a lie the compiler cannot catch, which is why generic code pairs a `void *`
with some other record of what it points at, such as a length, a tag or a known
convention.

## null is "no object", and dereferencing it is a crash

`nullptr` is the value a pointer holds when it points at no object. It is distinct from
every valid address, so it is the natural marker for "empty", "not found" or "end of
list". It cannot be dereferenced. Reading or writing through a null pointer is undefined
behaviour, and on Linux it ends the program at once:

```c
#include <stdio.h>

int main(void) {
    int *p = nullptr;
    printf("%d\n", *p);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
Segmentation fault
```

The *segmentation fault* is the hardware and the kernel refusing a read of address
zero, which no object occupies. This is the message `sh` prints, and the sandbox's zsh
terminal says `zsh: segmentation fault  ./prog` instead. A crash like this is the lucky
outcome, because the program dies loudly at the mistake. The habit to learn is to check
before you follow a pointer that might be null, with `if (p != nullptr) { ... *p ... }`,
especially for a pointer handed back by a function that reports failure by returning
null.

Before C23 this value was written `NULL`, a macro from several headers, or the bare
constant `0`. Those still work, and you will read a lot of code that uses them. `nullptr`
is better because it has a type of its own, `nullptr_t`, so it cannot be mistaken for
the integer `0` where the difference matters, such as in a variadic call.

## Check yourself

```quiz
id: void-roundtrip
question: Which use of a `void *` needs an explicit cast in C?
options:
  - text: "Reading the `int` it points at in one expression, as in `*(int *)p`."
    correct: true
    why: "`*p` on a `void *` does not compile, so to read through it in one expression you cast it to `int *` first. Assigning it to an `int *` variable needs no cast."
  - text: "Assigning an `int *` to a `void *`."
    why: An object pointer converts to `void *` implicitly, so no cast is needed.
  - text: "Comparing a `void *` with `nullptr`."
    why: That comparison is fine without a cast.
  - text: "Passing an `int *` to a function taking `void *`."
    why: That conversion is implicit, like any object pointer to `void *`.
explain: Object pointers convert to and from `void *` implicitly. Only reading through a `void *` directly needs a cast to a typed pointer first.
```

```quiz
id: trace-null-deref
question: "`int *p = nullptr; int x = *p;`. What happens when the program runs?"
options:
  - text: Undefined behaviour, and on Linux it is a segmentation fault.
    correct: true
    why: Dereferencing a null pointer is undefined, and the kernel traps the access to address zero.
  - text: "`x` becomes 0, since null is address zero."
    why: The address being zero does not make the read defined. It is undefined behaviour.
  - text: The compiler rejects it.
    why: It compiles cleanly, and the fault happens at run time.
  - text: "`x` becomes an unspecified garbage value, but the program continues."
    why: On Linux the access faults instead of returning garbage.
explain: Reading through `nullptr` is undefined, and here it faults. Guard with `if (p != nullptr)` first.
```

```quiz
id: why-void-no-deref
question: Why does `*p` fail to compile when `p` is a `void *`?
options:
  - text: "A `void *` has no target type, so `*` cannot know what or how much to read."
    correct: true
    why: Dereferencing needs a concrete type to size and interpret the bytes.
  - text: "Because `void *` is always null."
    why: A `void *` can hold any valid address, and being null is unrelated.
  - text: "Because `void *` is smaller than other pointers."
    why: It is the same width. The issue is the missing target type.
  - text: "It does compile, and `*p` yields a `void` value."
    why: 'It is rejected, because there is no object of type `void` to produce.'
explain: With no target type, `*` has no size or interpretation to use. Cast to a concrete pointer first.
```

## Build it yourself

```task
id: generic-slot
title: Carry an address through a void pointer
goal: |
  In `~/lab/pointers/generic`, write `main.c` that stores the address of an
  `int payload = 42;` in a `void *slot`, recovers it as an `int *`, and prints its value.
  Also declare an `int *empty = nullptr;` and report whether it is null. Print exactly:

  ```
  payload = 42
  empty is null: 1
  ```
hints:
  - "`void *slot = &payload;` needs no cast, and `int *typed = slot;` recovers it."
  - "`empty == nullptr` is `1` when `empty` is null, so print it with `%d`."
folder: /home/learner/lab/pointers/generic
setup: |
  mkdir -p /home/learner/lab/pointers/generic
  [ -f /home/learner/lab/pointers/generic/main.c ] && exit 0
  cat > /home/learner/lab/pointers/generic/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int payload = 42;
      printf("payload = 0\n");
      printf("empty is null: 0\n");
      return 0;
  }
  C
checks:
  - name: the program routes the value through a void pointer and checks null
    run: cy-run /home/learner/lab/pointers/generic
    expect: |-
      payload = 42
      empty is null: 1
  - name: the source uses a void pointer and nullptr
    run: grep -q 'void \*' /home/learner/lab/pointers/generic/main.c && grep -q 'nullptr' /home/learner/lab/pointers/generic/main.c
solution: |
  cd /home/learner/lab/pointers/generic
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int payload = 42;
      void *slot = &payload;
      int *typed = slot;
      printf("payload = %d\n", *typed);

      int *empty = nullptr;
      printf("empty is null: %d\n", empty == nullptr);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A `void *` is generic, but C still stops you from mixing incompatible typed pointers
without a cast. Assign an `int *` straight into a `double *`, and the two disagree about
how to read the bytes. The compilers differ in how firmly they stop you. GCC has made it
an error since version 14:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:4:17: error: initialization of 'double *' from incompatible pointer type 'int *' [-Wincompatible-pointer-types]
    4 |     double *d = &i;
      |                 ^
```

Clang reports the same mismatch as a warning and builds anyway:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:4:13: warning: incompatible pointer types initializing 'double *' with an expression of type 'int *' [-Wincompatible-pointer-types]
    4 |     double *d = &i;
      |             ^   ~~
1 warning generated.
```

`void *` is the only pointer you may convert to and from freely. Going directly between
two unrelated typed pointers is a type error, and routing the address through a
`void *` on purpose does not make it safe. It only silences the warning, so do it only
when you know what the address points at.
````
