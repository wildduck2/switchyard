---
id: const-and-pointers
title: const and pointers
summary: Read where const binds in a pointer declaration, tell a pointer-to-const from a const pointer, and use const to promise a function will not write through a pointer you hand it.
minutes: 15
objectives:
  - Tell `const int *` (pointer to const) from `int *const` (const pointer)
  - Read which part of a declaration const qualifies
  - Use a pointer-to-const parameter to promise a function will not modify the target
sources:
  - title: "cppreference: const type qualifier"
    url: https://en.cppreference.com/w/c/language/const
  - title: "cppreference: Pointer declaration"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "Modern C, 3rd edition: Qualifiers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "SEI CERT C: EXP05-C, do not cast away a const qualification"
    url: https://wiki.sei.cmu.edu/confluence/display/c/EXP05-C.+Do+not+cast+away+a+const+qualification
    kind: article
    note: Why const is a promise the compiler keeps, and what breaks when you defeat it.
---

When a function takes a pointer, the caller wants to know whether the function will
only read what it is pointed at, or might change it. In C the signature answers. The
`const` qualifier marks something as read-only, and on a pointer it can lock down two
different things, the object the pointer points at or the pointer itself. The two forms
look almost the same and mean opposite things, so this lesson is mostly about reading
the declaration correctly. Then it uses the common case, a parameter that is a pointer
to const, to make a function's promise part of its type.

## Two places const can go

Start from a plain `int *p`. A `const` can go on either side of the `*`, and the `*` is
the divider. A `const` to its left qualifies the pointed-to object, and a `const` to its
right qualifies the pointer:

```text
   const int *p;        int *const p;        const int *const p;
   ^^^^^^^^^               ^^^^^^^           both
   target is const        p is const        target and p are const

   *p = x;  illegal       p = y;  illegal    both illegal
   p = y;   allowed       *p = x; allowed
```

- `const int *p` is a pointer to const int. You may move `p` to point elsewhere, but you
  may not write `*p`, because the target is read-only through this pointer.
- `int *const p` is a const pointer to int. You may write `*p` as often as you like, but
  you may not point `p` somewhere else after it is initialized.
- `const int *const p` locks both.

Reading the declaration from right to left always works. `int *const p` reads "`p` is a
const pointer to int", and `const int *p` reads "`p` is a pointer to int that is const",
that is, to a const int. The lesson on reading declarations, later in this module, makes
this a general method. For now the two shapes are worth memorizing.

```c
#include <stdio.h>

int main(void) {
    int version = 3;
    int other   = 9;

    const int *to_const = &version;   // pointer to const int: cannot write *to_const
    int *const fixed    = &version;   // const pointer: cannot change fixed

    printf("*to_const = %d\n", *to_const);
    to_const = &other;                // allowed: the pointer may move
    printf("*to_const = %d\n", *to_const);

    *fixed = 4;                       // allowed: the target is writable
    printf("version   = %d\n", *fixed);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
*to_const = 3
*to_const = 9
version   = 4
```

`to_const` moved from `version` to `other` without complaint, because only the target is
const through it. `fixed` wrote `4` into `version`, because only the pointer is const.
Each is read-only in exactly one of the two ways.

## const is a promise the compiler enforces

A pointer to const does not make the object itself unchangeable, since `version` above
is an ordinary writable `int`. It limits what this pointer may do, so that a function can
state in its type that it only reads. Try to write through a pointer to const, and the
compiler stops you:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:8: error: assignment of read-only location '*p'
    5 |     *p = 32;
      |        ^
```

Clang words it as a read-only variable:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:5:8: error: read-only variable is not assignable
    5 |     *p = 32;
      |     ~~ ^
1 error generated.
```

This is why a function that only reads its argument should take `const int *`, not
`int *`. The signature tells every caller that the function will not change their
object, and the compiler makes the function keep that promise, because a body that
writes `*p` does not build. An interface that uses `const` this way documents itself and
catches a whole class of accidental writes at compile time, before any test runs.

The mirror mistake is trying to re-point a const pointer:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:7: error: assignment of read-only variable 'p'
    5 |     p = &b;
      |       ^
```

The message uses the same word, "read-only", but now about `p` itself, because the
`const` was on the pointer's side of the `*`.

## Check yourself

```quiz
id: which-is-const
question: Given `const int *p;`, which assignment is rejected by the compiler?
options:
  - text: "`*p = 5;`, because the pointed-to int is const through `p`."
    correct: true
    why: The `const` is left of the `*`, so the target is read-only, and writing `*p` is not allowed.
  - text: "`p = &other;`, because the pointer is const."
    why: That is the other shape, `int *const p`. Here the pointer may move.
  - text: Both assignments are rejected.
    why: Only the write through `*p` is rejected. Pointing `p` elsewhere is allowed.
  - text: Neither, because `const` on a pointer is only a hint.
    why: "`const` is enforced, and writing `*p` fails to compile."
explain: "`const int *p` makes the target read-only through `p`. `*p = 5` is not allowed, and moving `p` is fine."
```

```quiz
id: trace-const-param
question: "A function is declared `void show(const int *p)`. Inside, which line fails to compile?"
options:
  - text: "`*p = 0;`"
    correct: true
    why: The parameter is a pointer to const, so writing through it is rejected.
  - text: "`int x = *p;`"
    why: Reading through a pointer-to-const is exactly what it is for.
  - text: "`printf(\"%d\", *p);`"
    why: That reads the target, which is allowed.
  - text: "`p = p + 1;`"
    why: The pointer itself is not const here, so moving the local copy is allowed.
explain: "`const int *p` permits reading `*p` and moving `p`, but not writing `*p`."
```

```quiz
id: read-right-to-left
question: How do you read the declaration `int *const q = &n;`?
options:
  - text: "`q` is a const pointer to int, so `q` cannot point elsewhere, but `*q` is writable."
    correct: true
    why: Reading right to left, `q` is const, and it points to an int that is not const.
  - text: "`q` is a pointer to const int, so `*q` cannot be written."
    why: That is `const int *q`. Here the `const` is on the right of the `*`, so it binds the pointer.
  - text: Both `q` and `*q` are read-only.
    why: That needs `const` on both sides, `const int *const q`.
  - text: It is a syntax error.
    why: It is a valid declaration of a const pointer.
explain: 'Read right to left, "`q` is a const pointer to int." The pointer is fixed, and its target is writable.'
```

## Build it yourself

```task
id: readonly-accessor
title: Promise not to write
goal: |
  In `~/lab/pointers/readonly`, write `main.c` with a function
  `int peek(const int *p)` that returns `*p` and does not modify the target. In `main`,
  declare `int reading = 7;`, a `const int *view` pointing at it, and print exactly:

  ```
  peek = 7
  ```

  The parameter and the view must both be `const int *`, so the type states that nothing
  is written through them.
hints:
  - "The parameter type is `const int *p`, and the body returns `*p`."
  - "`const int *view = &reading;` gives a read-only view of `reading`."
folder: /home/learner/lab/pointers/readonly
setup: |
  mkdir -p /home/learner/lab/pointers/readonly
  [ -f /home/learner/lab/pointers/readonly/main.c ] && exit 0
  cat > /home/learner/lab/pointers/readonly/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int reading = 7;
      printf("peek = 0\n");
      return 0;
  }
  C
checks:
  - name: the accessor returns the value through the pointer
    run: cy-run /home/learner/lab/pointers/readonly
    expect: "peek = 7"
  - name: the source uses a pointer to const
    run: grep -q 'const int \*' /home/learner/lab/pointers/readonly/main.c
solution: |
  cd /home/learner/lab/pointers/readonly
  cat > main.c <<'C'
  #include <stdio.h>

  static int peek(const int *p) {
      return *p;
  }

  int main(void) {
      int reading = 7;
      const int *view = &reading;
      printf("peek = %d\n", peek(view));
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A plain `int *` does not quietly accept the address of a `const int`. Dropping `const`
takes an explicit cast, and the compiler warns when you do it by accident:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:4:14: warning: initialization discards 'const' qualifier from pointer target type [-Wdiscarded-qualifiers]
    4 |     int *w = &limit;
      |              ^
```

Clang names the same problem as an incompatible-pointer conversion:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:4:10: warning: initializing 'int *' with an expression of type 'const int *' discards qualifiers [-Wincompatible-pointer-types-discards-qualifiers]
    4 |     int *w = &limit;
      |          ^   ~~~~~~
1 warning generated.
```

The warning protects the promise. `limit` was declared `const`, and a plain `int *`
would let you write through it anyway, which for an object defined `const` is undefined
behaviour. If you mean to read, keep the pointer a `const int *`. Casting `const` away is
almost never the right move, and the CERT rule in this lesson's resources explains why.
````
