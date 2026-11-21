---
id: attributes
title: Function and variable attributes
summary: "C23 standardizes the [[...]] attribute syntax. Four attributes change what the compiler warns about: nodiscard flags an ignored result, maybe_unused silences a deliberately unused name, deprecated marks an old interface, and noreturn promises a function never comes back."
minutes: 15
objectives:
  - Mark a function `[[nodiscard]]` so ignoring its result is a warning
  - Silence a deliberately unused parameter or variable with `[[maybe_unused]]`
  - Mark a function `[[noreturn]]` and read the warning when it can in fact return
sources:
  - title: "Modern C, 3rd edition: Attributes"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "C23 attributes"
    url: https://en.cppreference.com/w/c/language/attributes
  - title: "N3220 (C23 working draft)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "GCC common function attributes"
    url: https://gcc.gnu.org/onlinedocs/gcc/Common-Function-Attributes.html
    kind: reference
    note: The GCC attributes behind the standard names, and the GNU-only ones C23 has no bracket form for.
---

An *attribute* is a note you attach to a declaration to tell the compiler something it
cannot infer from the code. It can say that a result must not be ignored, that an
unused name is deliberate, that an interface is on its way out, or that a function
never returns. C compilers have carried such notes for years as `__attribute__((...))`
extensions, each compiler with its own spelling. C23 standardizes the double-bracket
form `[[name]]`, so the four attributes in this lesson work on GCC and Clang alike.
They do not change what a correct program does. They change what the compiler tells
you, and a mistake the compiler can name is a mistake you fix before it ships.

## `[[nodiscard]]`: do not ignore this result

When a function returns a value you are meant to check, such as a status or a parsed
result, marking it `[[nodiscard]]` makes the compiler warn if a caller throws that
value away. Put the attribute before the return type:

```c
#include <stdio.h>

// the result says whether the port is in range; ignoring it hides a bad value
[[nodiscard]] static int port_ok(int raw) {
    return raw >= 0 && raw <= 65535;
}

int main(void) {
    port_ok(70000);        // result discarded
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra attr.c -o attr
attr.c: In function 'main':
attr.c:9:5: warning: ignoring return value of 'port_ok', declared with attribute 'nodiscard' [-Wunused-result]
    9 |     port_ok(70000);        // result discarded
      |     ^~~~~~~~~~~~~~
attr.c:4:26: note: declared here
    4 | [[nodiscard]] static int port_ok(int raw) {
      |                          ^~~~~~~
```

```console
$ clang -std=c23 -Wall -Wextra attr.c -o attr
attr.c:9:5: warning: ignoring return value of function declared with 'nodiscard' attribute [-Wunused-result]
    9 |     port_ok(70000);        // result discarded
      |     ^~~~~~~ ~~~~~
1 warning generated.
```

Both compilers raise `-Wunused-result` and point at the discarded call. `port_ok`
answers a yes or no question, and ignoring the answer is almost always a bug, which is
why the attribute exists. To silence the warning on purpose, assign the result to a
`[[maybe_unused]]` variable, or cast the call to `(void)`.

## `[[maybe_unused]]`: this one is meant to be unused

The opposite problem is a name you must declare but do not use, which draws a
`-Wunused` warning. Examples are a parameter that a callback signature forces on you,
or a variable used only in a debug build. Here a logging sink must accept a `level` it
ignores:

```c
static int record(int level, int value) {
    return value;
}
```

```console
$ gcc -std=c23 -Wall -Wextra mu.c -o mu
mu.c: In function 'record':
mu.c:3:23: warning: unused parameter 'level' [-Wunused-parameter]
    3 | static int record(int level, int value) {
      |                   ~~~~^~~~~
```

Mark the parameter `[[maybe_unused]]` and the warning goes away, while the parameter
stays in the signature:

```c
static int record([[maybe_unused]] int level, int value) {
    return value;
}
```

```console
$ gcc -std=c23 -Wall -Wextra mu2.c -o mu2
$
```

The build is clean, with no output. The attribute says "I know this is unused, and I
mean it". That is different from deleting the parameter, which would change the
signature, and better than a `(void)level;` line, a statement that does nothing and
exists only to quiet the warning.

## `[[deprecated]]`: still here, but stop using it

`[[deprecated]]` marks an interface that still works but should not be used in new
code. A call to it compiles and runs, with a warning that can carry a message:

```c
#include <stdio.h>
[[deprecated("use kib() instead")]]
static unsigned kb(unsigned n) { return n * 1000u; }
static unsigned kib(unsigned n) { return n * 1024u; }
int main(void) {
    printf("%u %u\n", kb(4), kib(4));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra dep.c -o dep
dep.c: In function 'main':
dep.c:6:5: warning: 'kb' is deprecated: use kib() instead [-Wdeprecated-declarations]
    6 |     printf("%u %u\n", kb(4), kib(4));
      |     ^~~~~~
dep.c:3:17: note: declared here
    3 | static unsigned kb(unsigned n) { return n * 1000u; }
      |                 ^~
$ ./dep
4000 4096
```

The program still prints both values, because deprecation is a warning, not an error.
The message inside `deprecated(...)` is printed with the warning, so you can point
callers at the replacement, and the note shows where the deprecated function is
declared.

## `[[noreturn]]`: this function never comes back

Some functions never return to their caller, because they end the program or loop
forever. `[[noreturn]]` promises that. The compiler can then skip generating code for
what happens after the call, since nothing does, and it can warn you if the function
can in fact return, which would break the promise.

```c
#include <stdio.h>
#include <stdlib.h>

[[noreturn]] static void fatal(int code) {
    printf("fatal error %d\n", code);
    exit(code);
}

static int half(int n) {
    if (n % 2 != 0)
        fatal(2);          // the compiler knows control stops here
    return n / 2;
}

int main(void) {
    printf("%d\n", half(10));
    printf("%d\n", half(7));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra nr.c -o nr && ./nr
5
fatal error 2
```

`half(10)` prints 5. `half(7)` calls `fatal`, which prints and exits with status 2, so
the second `printf` in `main` never runs. Because `fatal` is `[[noreturn]]`, the
compiler does not warn that `half` might reach its end without returning on the odd
path, since it knows `fatal` does not come back. Break that promise with a
`[[noreturn]]` function that falls off its end, and both compilers object:

```c
[[noreturn]] static void fatal(int code) {
    printf("fatal error %d\n", code);
}      // falls off the end: it DOES return
```

```console
$ gcc -std=c23 -Wall -Wextra nrbug.c -o nrbug
nrbug.c: In function 'fatal':
nrbug.c:4:1: warning: 'noreturn' function does return
    4 | }      // falls off the end: it DOES return
      | ^
```

```console
$ clang -std=c23 -Wall -Wextra nrbug.c -o nrbug
nrbug.c:4:1: warning: function declared 'noreturn' should not return [-Winvalid-noreturn]
    4 | }      // falls off the end: it DOES return
      | ^
1 warning generated.
```

GCC says "`noreturn` function does return", and Clang names the flag
`-Winvalid-noreturn`. A `[[noreturn]]` function must never return, which it ensures by
calling `exit` or `abort`, by looping forever, or by something similar.

```quiz
id: nodiscard-point
question: "What does `[[nodiscard]]` on a function do?"
options:
  - text: "Makes the compiler warn if a caller ignores the return value"
    correct: true
    why: It turns a discarded result into a `-Wunused-result` warning.
  - text: "Makes the function return void"
    why: It does not change the return type. The function still returns its value, and the caller is now nudged to use it.
  - text: "Prevents the function from being called more than once"
    why: It has nothing to do with how often the function is called. It is about the returned value being used.
  - text: "Frees the returned value automatically"
    why: C has no automatic cleanup, and the attribute only affects a warning.
explain: "`[[nodiscard]]` makes ignoring the result a warning, `-Wunused-result`. It is for functions whose return value, such as a status or a result, should not be thrown away."
```

```quiz
id: noreturn-warning
question: "A function is marked `[[noreturn]]` but has a path that reaches its closing brace and returns. What happens?"
options:
  - text: "The compiler warns that the noreturn function can return"
    correct: true
    why: GCC and Clang both warn, Clang under `-Winvalid-noreturn`, because the promise is broken.
  - text: "Nothing, because the attribute is only a hint"
    why: Both compilers actively check and warn when a noreturn function can return.
  - text: "A hard error that stops compilation"
    why: It is a warning, not an error, though you should treat it as a real bug.
  - text: "The function's return value is discarded silently"
    why: A noreturn function returns nothing. The issue is that it returns at all, and the compiler says so.
explain: "`[[noreturn]]` promises the function never returns. If a path can reach the end and return, both compilers warn, and on Clang the flag is `-Winvalid-noreturn`."
```

## Silence the warning the right way

A function shaped like a callback must keep a parameter it does not use. The clean fix
is the attribute, instead of deleting the parameter or adding a statement that does
nothing.

```task
id: mark-unused
title: Keep the parameter, drop the warning
goal: |
  In `~/lab/expressions-control-and-functions/attrs`, `record(level, value)` in
  `log.c` ignores its `level` parameter, so `-Wall -Wextra` warns about an unused
  parameter and the build is not clean. Mark `level` with `[[maybe_unused]]` so the
  build is clean, keeping the parameter in the signature.
hints:
  - "The attribute goes right before the parameter: `[[maybe_unused]] int level`."
  - "Do not delete `level`, because the signature in `log.h` must still match."
folder: /home/learner/lab/expressions-control-and-functions/attrs
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/attrs
  cd /home/learner/lab/expressions-control-and-functions/attrs
  [ -f log.h ] || cat > log.h <<'H'
  int record(int level, int value);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "log.h"
  int main(void) { printf("%d\n", record(3, 99)); return 0; }
  M
  [ -f log.c ] || cat > log.c <<'C'
  #include "log.h"
  // this sink ignores the level, but the signature must keep it
  int record(int level, int value) {
      return value;
  }
  C
checks:
  - name: the build is clean under -Wall -Wextra
    run: cy-build /home/learner/lab/expressions-control-and-functions/attrs
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/attrs
  cat > log.c <<'C'
  #include "log.h"
  int record([[maybe_unused]] int level, int value) {
      return value;
  }
  C
  cy-build .
```

````mistakes
The GNU `__attribute__((...))` spelling with a C23 attribute's name does not do what
you want. GCC's name for the discard attribute is `warn_unused_result`, not
`nodiscard`, so `__attribute__((nodiscard))` is an unknown attribute, and GCC drops it
with only a warning:

```console
$ gcc -std=c23 -Wall -Wextra old.c -o old
old.c:2:1: warning: 'nodiscard' attribute directive ignored [-Wattributes]
    2 | __attribute__((nodiscard)) static int ok(int v) { return v >= 0; }
      | ^~~~~~~~~~~~~
$ ./old
```

The attribute is ignored, as `-Wattributes` says, so the discarded result in `main`
draws no `-Wunused-result` warning at all, and the protection you thought you had is
gone. The standard C23 form `[[nodiscard]]` works on both compilers and warns as
intended. Prefer the bracket form, and use `__attribute__` only for a GCC attribute
that C23 has no standard name for.
````
