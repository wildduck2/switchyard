---
id: generic
title: _Generic and embed
summary: Dispatch a macro on the type of its argument with _Generic, and pull a file's bytes straight into an array at compile time with C23's #embed.
minutes: 16
objectives:
  - Write a type-generic macro with _Generic that chooses a value or function by the argument's type
  - Explain that _Generic picks by type at compile time and does not evaluate its controlling expression
  - Embed a file's bytes into an array with #embed and read the result
sources:
  - title: "cppreference: Generic selection"
    url: https://en.cppreference.com/w/c/language/generic
  - title: "cppreference: #embed"
    url: https://en.cppreference.com/w/c/preprocessor/embed
  - title: "N3220 (C23 working draft): 6.5.1.1 Generic selection"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "GCC 15 release notes: C23 features"
    url: https://gcc.gnu.org/gcc-15/changes.html
    kind: docs
    note: Lists the C23 features GCC 15 implements, including #embed and generic selection.
---

A macro is text substitution, so it has never cared what type its argument is. `SCALE(x)`
pastes `x` whether `x` is an `int` or a `double`. C11 added one construct that lets a macro
choose by type after all, `_Generic`. C23 added `#embed`, which pulls raw file data into a
program, a job that used to need a separate tool. This lesson covers both, the type-generic
macro and the directive that turns a file into an array.

## `_Generic`: choosing by type

A *generic selection*, `_Generic(expr, type1: val1, type2: val2, default: val)`, is an
expression whose value is the association whose type matches the type of `expr`. The match
happens at compile time, on the type alone, and `expr` itself is not evaluated. Wrapped in
a macro, it gives one name a different meaning for each argument type. In `generic.c` it
maps a value to the name of its type:

```c
#include <stdio.h>

#define type_str(x) _Generic((x),    \
    int:          "int",             \
    unsigned int: "unsigned int",    \
    long:         "long",            \
    double:       "double",          \
    char *:       "char *",          \
    default:      "other")

int main(void) {
    int        port = 443;
    double     load = 0.75;
    char      *host = "db";
    unsigned   mask = 0xffu;

    printf("port -> %s\n", type_str(port));
    printf("load -> %s\n", type_str(load));
    printf("host -> %s\n", type_str(host));
    printf("mask -> %s\n", type_str(mask));
    printf("1+1  -> %s\n", type_str(1 + 1));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra generic.c -o prog
$ ./prog
port -> int
load -> double
host -> char *
mask -> unsigned int
1+1  -> int
```

Each call chose the association matching the argument's type. `mask` is `unsigned int`,
and `1 + 1` has type `int`. The `default:` arm catches anything with no explicit match.
Because the selection is by type, not value, `_Generic` is how a header offers one tidy
name over several typed functions, the way `<tgmath.h>` gives you one `sqrt` for `float`,
`double` and `long double`.

## Dispatching to a function by type

The association values are ordinary expressions, so they can be function names. Pick the
function with `_Generic` and then call the result, and one macro calls the right typed
function, as in `dispatch.c`:

```c
#include <stdio.h>

static void put_int(int v)    { printf("int %d\n", v); }
static void put_double(double v) { printf("double %.2f\n", v); }

#define put(x) _Generic((x), \
    int:    put_int,         \
    double: put_double)(x)

int main(void) {
    put(42);
    put(3.14);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra dispatch.c -o prog
$ ./prog
int 42
double 3.14
```

`_Generic((x), ...)` evaluates to the function name `put_int` or `put_double`, and the
trailing `(x)` calls it. The argument `x` is written twice in the macro, once as the
selector and once in the call. The selector is never evaluated, so a side effect in the
argument still happens only once, in the call, and `put(i++)` adds one to `i`. Add a second
use of `x` to the body, though, and the double evaluation from the first lesson comes
back.

```quiz
id: generic-by-type
question: "With `#define sz(x) _Generic((x), int: 1, long: 2, double: 3, default: 0)`, what is `sz(2.5f)` (a float)?"
options:
  - text: "0, because `float` matches none of the listed types and falls to `default`."
    correct: true
    why: "`_Generic` matches the exact type, and `float` is not `double`, so only `default` applies."
  - text: "3, because `float` promotes to `double`."
    why: "`_Generic` does not apply the usual promotions to its controlling expression, so the type must match a listed one exactly."
  - text: "1, the first association."
    why: "There is no fallthrough from left to right. An unmatched type goes to `default`, not the first arm."
  - text: "It fails to compile."
    why: "A `default:` arm is present, so an unmatched type is well defined and selects it."
explain: "`_Generic` selects by exact type with no promotion. `float` matches neither `int`, `long` nor `double`, so `sz(2.5f)` is the `default` value, 0. Without a `default`, it would be a compile error."
```

## `#embed`: a file as an array

Before C23, building a file's bytes into a program meant a tool in the build that rewrote
the file as C source. C23 adds `#embed "file"`, a directive that expands to the file's bytes
as a comma-separated list of integers, ready to drop inside an array initializer, as in
`embed.c`:

```c
#include <stdio.h>

static const unsigned char banner[] = {
#embed "banner.txt"
};

int main(void) {
    printf("banner is %zu bytes\n", sizeof banner);
    fwrite(banner, 1, sizeof banner, stdout);
    printf("first byte = 0x%02x\n", banner[0]);
    return 0;
}
```

Put the line `switchyard` in `banner.txt`, and the array holds its bytes:

```console
$ echo switchyard > banner.txt
$ gcc -std=c23 -Wall -Wextra embed.c -o prog
$ ./prog
banner is 11 bytes
switchyard
first byte = 0x73
```

The preprocessor expanded `#embed` into exactly the integers the file holds, which you can
see with `-E`:

```console
$ gcc -E embed.c | sed -n '/static const unsigned char banner/,/};/p'
static const unsigned char banner[] = {
       115,119,105,116,99,104,121,97,114,100,10
};
```

That is eleven bytes, the ten letters of `switchyard` plus the trailing newline. `0x73`,
or 115, is `s`, and `10` is `\n`. The data is part of the binary now, with no file to open
at run time and no code generator in the build. A companion operator,
`__has_embed("file")`, works in a `#if` the way `__has_include` does, so a build can check
that a resource is present before it embeds it. It is 0 when the file is missing, 1 when it
has data and 2 when it is empty.

```quiz
id: embed-size
question: "A file `key.bin` holds exactly 4 bytes. After `static const unsigned char k[] = {\n#embed \"key.bin\"\n};`, what is `sizeof k`?"
options:
  - text: "4, one array element per byte of the file."
    correct: true
    why: "`#embed` expands to one integer per byte, so the array has exactly as many elements as the file has bytes."
  - text: "5, because a terminating NUL is appended."
    why: "`#embed` adds nothing. It is not a string literal, so there is no extra NUL."
  - text: "1, because the whole file is one element."
    why: "Each byte becomes its own `unsigned char` element, not one aggregate."
  - text: "It depends on the file's contents."
    why: "The element count is the byte count, and only the values depend on the contents."
explain: "`#embed` produces one integer constant per byte, so an `unsigned char` array initialized from a 4-byte file has `sizeof` 4. Nothing is added or removed."
```

## Write a type-generic macro

```task
id: generic-kind
title: Name a value's type with _Generic
goal: |
  In `~/lab/the-preprocessor/kind`, finish `kind.h` so the macro `kind(x)` returns a string
  naming the type of `x`: `"int"` for an `int`, `"double"` for a `double`, `"char *"` for a
  `char *`, and `"other"` for anything else. The starter has only the `default` arm, so
  everything reports `other`. Add the three typed associations. `main.c` prints the kind of
  an `int`, a `double` and a `char *`, and must print exactly:

  ```
  int
  double
  char *
  ```
hints:
  - "Each arm is `type: \"name\"`, and the arms are separated by commas inside `_Generic((x), ...)`."
  - "Keep the `default: \"other\"` arm last for any type you did not list."
  - "`_Generic` matches the exact type, so list `char *`, not `char` or `const char *`."
folder: /home/learner/lab/the-preprocessor/kind
setup: |
  mkdir -p /home/learner/lab/the-preprocessor/kind
  cd /home/learner/lab/the-preprocessor/kind
  [ -f kind.h ] || cat > kind.h <<'H'
  #ifndef KIND_H
  #define KIND_H

  #define kind(x) _Generic((x), \
      default: "other")

  #endif /* KIND_H */
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "kind.h"

  int main(void) {
      int    a = 1;
      double b = 2.0;
      char  *c = "x";
      printf("%s\n", kind(a));
      printf("%s\n", kind(b));
      printf("%s\n", kind(c));
      return 0;
  }
  M
checks:
  - name: each value reports its own type, not the default
    run: cy-run /home/learner/lab/the-preprocessor/kind
    expect: |-
      int
      double
      char *
solution: |
  cd /home/learner/lab/the-preprocessor/kind
  cat > kind.h <<'H'
  #ifndef KIND_H
  #define KIND_H

  #define kind(x) _Generic((x), \
      int:    "int",            \
      double: "double",         \
      char *: "char *",         \
      default: "other")

  #endif /* KIND_H */
  H
  cy-run /home/learner/lab/the-preprocessor/kind
```

````mistakes
`_Generic` without a `default:` arm demands an exact match, and a type you forgot to list is
not a warning but a hard error, because there is no value for the selection to have. This
`nomatch.c` drops the `default` and passes a `char *` the list does not cover:

```c
#include <stdio.h>
#define type_str(x) _Generic((x), int: "int", double: "double")
int main(void) {
    char *host = "localhost";
    printf("%s\n", type_str(host));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra nomatch.c -o prog
nomatch.c: In function 'main':
nomatch.c:2:30: error: '_Generic' selector of type 'char *' is not compatible with any association
    2 | #define type_str(x) _Generic((x), int: "int", double: "double")
      |                              ^
nomatch.c:5:20: note: in expansion of macro 'type_str'
    5 |     printf("%s\n", type_str(host));
      |                    ^~~~~~~~
```

Clang words it from the call site:

```console
$ clang -std=c23 -Wall -Wextra nomatch.c -o prog
nomatch.c:5:20: error: controlling expression type 'char *' not compatible with any generic association type
    5 |     printf("%s\n", type_str(host));
      |                    ^~~~~~~~~~~~~~
nomatch.c:2:30: note: expanded from macro 'type_str'
    2 | #define type_str(x) _Generic((x), int: "int", double: "double")
      |                              ^~~
1 error generated.
```

`not compatible with any association` is `_Generic` telling you the argument's type is not
in the list. Sometimes that is the signal you want, a compile-time guard that allows only
the listed types. Add the type or add a `default:`, depending on which you want. Watch
exactly which type arrives, too. The controlling expression goes through the same
conversions as any value, so an array or a string literal arrives as a `char *`, and a
`const int` arrives as an `int`. A `const char *` keeps its `const`, though, because the
`const` belongs to what it points at, so a `_Generic` that lists only `char *` misses it.
````
