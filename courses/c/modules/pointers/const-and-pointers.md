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

When a function takes a pointer, the caller has a question: will you only read what I
point you at, or might you change it? C lets the signature answer. The **`const`**
qualifier marks something as read-only, and on a pointer there are two different things
it can lock down: the object the pointer points at, or the pointer itself. The two read
almost the same and mean opposite things, so this lesson is mostly about reading the
declaration correctly, then using the common case, a pointer-to-const parameter, to make
a function's promise part of its type.

## Two places const can go

Start from a plain `int *p`. There are two slots a `const` can land in, on either side of
the `*`, and the `*` is the divider: a `const` to its left qualifies the pointed-to
object, a `const` to its right qualifies the pointer.

```text
   const int *p;        int *const p;        const int *const p;
   ^^^^^^^^^               ^^^^^^^           both
   target is const        p is const        target and p are const

   *p = x;  illegal       p = y;  illegal    both illegal
   p = y;   allowed       *p = x; allowed
```

- `const int *p` is a **pointer to const int**: you may move `p` to point elsewhere, but
  you may not write `*p`. The target is read-only *through this pointer*.
- `int *const p` is a **const pointer to int**: you may write `*p` all you like, but you
  may not re-point `p` after it is initialized.
- `const int *const p` locks both.

A trick that always works: read the declaration right to left. `int *const p` reads
"`p` is a const pointer to int"; `const int *p` reads "`p` is a pointer to int that is
const", that is, to a const int. The next lesson on reading declarations makes this a
general method; here the two shapes are worth memorizing outright.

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

`to_const` moved from `version` to `other` without complaint, because only the *target*
is const through it, not the pointer. `fixed` wrote `4` into `version`, because only the
*pointer* is const, not the target. Each is read-only in exactly one of the two ways.

## const is a promise the compiler enforces

The point of a pointer-to-const is not to protect a truly immutable value, `version`
above is an ordinary writable `int`. It is to constrain what *this pointer* may do, so a
function can state in its type that it only reads. Try to write through a
pointer-to-const and the compiler stops you:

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
`int *`. The signature tells every caller "I will not change your object", and the
compiler makes the function keep that promise: if the body tries to write `*p`, it will
not build. A `const`-correct interface is self-documenting and catches a whole class of
accidental writes at compile time, before any test runs.

The mirror mistake is trying to re-point a const pointer:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:5:7: error: assignment of read-only variable 'p'
    5 |     p = &b;
      |       ^
```

Same word, "read-only", but now about `p` itself, because the `const` was on the
pointer's side of the `*`.

## Check yourself

```quiz
id: which-is-const
question: Given `const int *p;`, which assignment is rejected by the compiler?
options:
  - text: "`*p = 5;`, because the pointed-to int is const through `p`."
    correct: true
    why: The `const` is left of the `*`, so the target is read-only; writing `*p` is illegal.
  - text: "`p = &other;`, because the pointer is const."
    why: That is the other shape, `int *const p`. Here the pointer may move.
  - text: Both assignments are rejected.
    why: Only the write through `*p` is; re-pointing `p` is allowed.
  - text: Neither; `const` on a pointer is only a hint.
    why: "`const` is enforced: writing `*p` fails to compile."
explain: "`const int *p` makes the target read-only through `p`. `*p = 5` is illegal; moving `p` is fine."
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
  - text: "`q` is a const pointer to int: `q` cannot be re-pointed, but `*q` is writable."
    correct: true
    why: Reading right to left, `q` is const, and it points to a (non-const) int.
  - text: "`q` is a pointer to const int: `*q` cannot be written."
    why: That is `const int *q`. Here the `const` is on the right of the `*`, so it binds the pointer.
  - text: Both `q` and `*q` are read-only.
    why: That needs `const` on both sides, `const int *const q`.
  - text: It is a syntax error.
    why: It is a valid declaration of a const pointer.
explain: 'Read right to left: "`q` is a const pointer to int." The pointer is fixed; its target is writable.'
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
  - "The parameter type is `const int *p`; return `*p`."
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
A frequent surprise is that a plain `int *` will not silently accept the address of a
`const int`: dropping const needs an explicit cast, and the compiler warns when you do
it by accident.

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

The warning is protecting the promise: `limit` was declared `const`, and a plain `int *`
would let you write through it anyway. If you mean to read, keep the pointer `const int
*`. If you genuinely must cast const away, that is a code smell the CERT rule above
explains, and it is almost never the right move.
````
