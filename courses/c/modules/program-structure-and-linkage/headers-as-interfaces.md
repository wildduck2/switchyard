---
id: headers-as-interfaces
title: Headers as interfaces
summary: "A header is the contract a unit offers the rest of the program: the declarations callers need and nothing else. The implementation and its private helpers stay in the .c, hidden behind that contract."
minutes: 15
objectives:
  - Decide what belongs in a header and what belongs in a source file
  - Keep a unit's helpers private with static so the header stays small
  - Explain why a function definition in a header breaks when two units include it
sources:
  - title: "cppreference: Source file inclusion"
    url: https://en.cppreference.com/w/c/preprocessor/include
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC cpp: Header Files"
    url: https://gcc.gnu.org/onlinedocs/cpp/Header-Files.html
resources:
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: The chapter on program structure argues for narrow headers and hidden implementation.
---

You have been including headers since the first lesson. Now you write them well. A
*header* is an interface. It states what a translation unit offers to everyone else, in
just enough detail for the compiler to check a call. Everything a caller does not need
stays out of it, in the `.c` file. A good header reads like a table of contents for one
capability. A bad one leaks the implementation, and every change to it ripples through
the whole program. This lesson is about drawing that line.

## What goes in the header

Say you are parsing comma-separated lines. The capability is splitting a line into
fields. The interface a caller needs is a view type and one function, so those are all
that `field.h` holds:

```c
#ifndef FIELD_H
#define FIELD_H

#include <stddef.h>

/* A view into one comma-separated field: a pointer and a length, no copy. */
struct field {
    const char *start;
    size_t len;
};

/* Fill out[] with up to max fields from line; return how many were found. */
size_t split_fields(const char *line, struct field *out, size_t max);

#endif
```

A header carries the declarations the caller needs. Those are function prototypes, the
`struct` and `typedef` types that appear in them, `enum` and `#define` constants that are
part of the interface, and `extern` declarations for shared variables. It should not carry
a function body or a variable definition, for the reason the last two lessons built
toward, which this lesson finishes. The `#ifndef FIELD_H` wrapper is an *include guard*,
which [[the-preprocessor]] covers. It stops the header's text from being pasted twice into
one unit.

## What stays in the source

The implementation, and anything it uses that no caller should see, lives in `field.c`.
Here the separator test is a private helper, marked `static` so it never reaches the
program's shared namespace:

```c
#include "field.h"

static int is_sep(char c) { return c == ','; }   /* internal: not in the header */

size_t split_fields(const char *line, struct field *out, size_t max) {
    size_t n = 0;
    const char *start = line;
    for (const char *p = line; ; p++) {
        if (*p == '\0' || is_sep(*p)) {
            if (n < max) {
                out[n].start = start;
                out[n].len = (size_t)(p - start);
                n++;
            }
            if (*p == '\0') break;
            start = p + 1;
        }
    }
    return n;
}
```

A caller, `main.c`, includes only the header and uses the one public function:

```c
#include <stdio.h>
#include "field.h"

int main(void) {
    struct field fields[8];
    size_t n = split_fields("alice,30,berlin", fields, 8);
    printf("%zu fields\n", n);
    for (size_t i = 0; i < n; i++)
        printf("[%.*s]\n", (int)fields[i].len, fields[i].start);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c field.c -o field
$ ./field
3 fields
[alice]
[30]
[berlin]
```

`is_sep` is nowhere in the header, so no caller can depend on it, and you are free to
rename or delete it tomorrow. That freedom is the reason for a narrow interface. What the
header does not promise, you can change. Keeping the separator logic `static` also means
another unit may define its own `is_sep` with no clash, exactly as the last lesson
showed.

## The rule the header obeys

Why can a header hold a prototype but not a function body? Because a header is copied
verbatim into every unit that includes it. A prototype copied into ten units is ten
harmless declarations. A function body copied into ten units is ten definitions, and the
one-definition rule allows only one. Put a body in a header, `util.h`:

```c
#ifndef UTIL_H
#define UTIL_H

/* WRONG: a definition in a header. Every TU that includes it gets its own copy. */
int clamp(int x, int lo, int hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

#endif
```

Include it in two units. The first, `a.c`, has `main`:

```c
#include <stdio.h>
#include "util.h"

int main(void) {
    printf("%d\n", clamp(150, 0, 100));
    return 0;
}
```

The second is `b.c`:

```c
#include "util.h"

int percent(int x) { return clamp(x, 0, 100); }
```

Link them, and the two copies collide:

```console
$ gcc -std=c23 -Wall -Wextra a.c b.c -o app
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccYFdOsJ.o: in function `clamp':
b.c:(.text+0x0): multiple definition of `clamp'; /tmp/cc0TmA5Z.o:a.c:(.text+0x0): first defined here
collect2: error: ld returned 1 exit status
```

Note what the include guard did not do. A guard stops a header from being pasted twice
into one unit, but it does nothing about two different units each including the header
once. Guards and the one-definition rule solve different problems. The fix is structural.
Leave a prototype in the header and move the body to a single `.c` file. There is a real
reason to want a body visible in a header, speed, and C has a precise mechanism for it,
`inline`, which the next lesson covers.

```quiz
id: belongs-in-header
question: Which of these belongs in a header rather than in the `.c` file?
options:
  - text: "The prototype `size_t split_fields(const char *line, struct field *out, size_t max);`"
    correct: true
    why: A prototype is a declaration callers need, and copying it into many units is harmless.
  - text: "The body of a private helper like `is_sep`."
    why: A helper and its body stay in the `.c`, and `static` keeps the helper off the program's shared namespace.
  - text: "The definition `int g_count = 0;`"
    why: A variable definition in a header is copied into every unit and breaks the one-definition rule. Declare it `extern` instead.
  - text: "The body of `split_fields`."
    why: A function body in a header becomes a definition in every including unit, colliding at link time.
explain: "Headers carry the declarations the caller needs, meaning prototypes, the types used in them and interface constants. Bodies and definitions stay in one `.c`."
```

```quiz
id: guard-scope
question: "A header defines a function body but is wrapped in a correct `#ifndef` include guard. Two different `.c` files include it and are linked. What happens?"
options:
  - text: "A `multiple definition` link error, because the guard does not stop two separate units from each getting a copy."
    correct: true
    why: An include guard prevents double inclusion within one unit, not duplication across units.
  - text: "It links fine, because the guard ensures the body appears only once in the program."
    why: The guard acts per unit, not per program, so each unit still gets its own definition.
  - text: "A compile error on the second include in each file."
    why: Each file includes it once and compiles. The collision comes at the linker, across the two units.
  - text: "Only a warning, since the two bodies are identical."
    why: Identical or not, two external definitions of one function are a hard linker error.
explain: "Include guards stop a header being pasted twice into one unit. They cannot stop two units from each defining a function the header's body creates. That needs the body in a single `.c`, or `inline`."
```

## Draw the interface yourself

```task
id: field-interface
title: Put the interface in a header and the work in a source
goal: |
  In `~/lab/program-structure-and-linkage/fields`, `main.c` is written and uses a field
  splitter through `"field.h"`, but neither `field.h` nor `field.c` exists yet. Create
  them so the interface is clean:

  - `field.h` declares `struct field { const char *start; size_t len; };`, including
    `<stddef.h>` for `size_t`, and the prototype
    `size_t split_fields(const char *line, struct field *out, size_t max);`. Wrap it in an
    include guard.
  - `field.c` defines `split_fields` so it fills `out[]` with each comma-separated field
    as a `start` pointer and a `len`, up to `max`, and returns how many it found. Keep any
    helper you write `static`.

  The program prints exactly:

  ```
  3 fields
  [alice]
  [30]
  [berlin]
  ```

  Build with `gcc main.c field.c -o fields`. One check runs the program with `cy-run`, and
  the other links `field.c` against a hidden test with `cy-test`.
hints:
  - "Walk the line once. At each comma and at the terminating `\\0`, record the field that just ended, its start pointer and its length `p - start`."
  - "A helper such as `is_sep` belongs in `field.c` and should be `static`, because it is not part of the interface."
folder: /home/learner/lab/program-structure-and-linkage/fields
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/fields
  cd /home/learner/lab/program-structure-and-linkage/fields
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "field.h"

  int main(void) {
      struct field fields[8];
      size_t n = split_fields("alice,30,berlin", fields, 8);
      printf("%zu fields\n", n);
      for (size_t i = 0; i < n; i++)
          printf("[%.*s]\n", (int)fields[i].len, fields[i].start);
      return 0;
  }
  C
checks:
  - name: the program splits the line into three fields
    run: cy-run /home/learner/lab/program-structure-and-linkage/fields
    expect: |-
      3 fields
      [alice]
      [30]
      [berlin]
  - name: split_fields is correct for other lines
    run: |
      cy-test /home/learner/lab/program-structure-and-linkage/fields <<'C'
      #include <cy/assert.h>
      #include <string.h>
      #include "field.h"

      CY_TEST(splitting) {
          struct field f[4];
          CY_ASSERT_EQ(split_fields("a,b,c", f, 4), 3);
          CY_ASSERT_EQ(f[0].len, 1);
          CY_ASSERT_EQ(split_fields("solo", f, 4), 1);
          CY_ASSERT_EQ(f[0].len, 4);
          CY_ASSERT_EQ(split_fields("x,,z", f, 4), 3);
          CY_ASSERT_EQ(f[1].len, 0);
      }
      C
    expect: ok
solution: |
  cd /home/learner/lab/program-structure-and-linkage/fields
  cat > field.h <<'C'
  #ifndef FIELD_H
  #define FIELD_H

  #include <stddef.h>

  struct field {
      const char *start;
      size_t len;
  };

  size_t split_fields(const char *line, struct field *out, size_t max);

  #endif
  C
  cat > field.c <<'C'
  #include "field.h"

  static int is_sep(char c) { return c == ','; }

  size_t split_fields(const char *line, struct field *out, size_t max) {
      size_t n = 0;
      const char *start = line;
      for (const char *p = line; ; p++) {
          if (*p == '\0' || is_sep(*p)) {
              if (n < max) {
                  out[n].start = start;
                  out[n].len = (size_t)(p - start);
                  n++;
              }
              if (*p == '\0') break;
              start = p + 1;
          }
      }
      return n;
  }
  C
  gcc main.c field.c -o fields
  ./fields
```

````mistakes
When a header feels like the natural home for a one-line helper, the temptation is to
define it there just this once. Nothing complains while only one unit includes the header,
which is what makes the trap quiet. Before `b.c` existed, `util.h` with its body built
fine:

```console
$ gcc -std=c23 -Wall -Wextra a.c -o app
$ ./app
100
```

It breaks the day a second unit includes the header, as `b.c` did above, with the
`multiple definition` error. The header did not change, and a new caller only included it.
A definition in a header is a build failure waiting for its second includer. Keep bodies in
a `.c`, and if you truly need one visible in a header, use `inline` and its one-definition
rule, which the next lesson lays out exactly.
````
