---
id: variadic-functions
title: Variadic functions
summary: A variadic function takes a variable number of arguments, the way printf does. <stdarg.h> walks them, but nothing in the language records how many there are or their types, so you pass a count or a sentinel, and you read each argument as its promoted type.
minutes: 16
objectives:
  - Walk a variable argument list with va_start, va_arg and va_end
  - Pass a count or a sentinel, because the callee cannot discover the argument count
  - Read each argument as its promoted type, reading float as double
sources:
  - title: "Modern C, 3rd edition: Variadic functions"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "Variadic functions and <stdarg.h>"
    url: https://en.cppreference.com/w/c/variadic
  - title: "stdarg.h(0p)"
    url: https://man7.org/linux/man-pages/man0/stdarg.h.0p.html
resources:
  - title: "va_arg"
    url: https://en.cppreference.com/w/c/variadic/va_arg
    kind: reference
    note: "How va_arg reads one argument, and the undefined cases: wrong type, or reading past the last argument."
---

`printf` takes a different number of arguments each time you call it. A function like
that is *variadic*. Its parameter list ends in `...`, meaning "and then some more
arguments I will not name". The header `<stdarg.h>` gives you the tools to walk those
extra arguments one at a time. What it does not give you is any record of how many
there are or what types they have, because the language throws that information away
at the call. So every variadic function needs a convention by which the caller says how
far to walk, and the callee has to know each argument's type in advance. Get either
wrong and the behavior is undefined.

## Walking the arguments

Four pieces from `<stdarg.h>` do the work. A `va_list` is the cursor over the extra
arguments. `va_start` points it at the first one, `va_arg` reads the current argument
as a type you name and advances, and `va_end` releases the cursor. Here is a function
that sums `n` integers, where `n` is passed first so that the function knows when to
stop:

```c
#include <stdio.h>
#include <stdarg.h>

// the count must be passed: the callee cannot discover how many it got
static long sum(int n, ...) {
    va_list ap;
    va_start(ap, n);
    long total = 0;
    for (int i = 0; i < n; i++)
        total += va_arg(ap, int);     // read one int, advance
    va_end(ap);
    return total;
}

int main(void) {
    printf("%ld\n", sum(3, 10, 20, 30));
    printf("%ld\n", sum(5, 1, 2, 3, 4, 5));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra va.c -o va && ./va
60
15
```

`sum(3, 10, 20, 30)` walks three `int` arguments and adds them to 60, and
`sum(5, ...)` walks five and gets 15. `va_arg(ap, int)` has to be told the type
because the arguments arrive as raw bytes, with nothing to say that one is an `int`.
The loop runs exactly `n` times because `n` told it to. Nothing stops you from reading
a fourth argument that was never passed, and nothing would warn you, so the count is
the only thing that keeps the walk in bounds.

## Why a count or a sentinel is mandatory

The callee cannot find out how many arguments it received. There is no length and no
terminator unless you put one there. There are two conventions:

- A count, as in `sum`, where the first argument says how many follow. This is also how
  `printf` works, indirectly, since the format string's `%` conversions say how many
  arguments to expect and of what types.
- A sentinel, a fixed end marker after the real arguments, which the callee reads up
  to. C23 makes a design without a count cleaner. `va_start` no longer needs the name
  of the last fixed parameter, and a variadic function no longer needs a named
  parameter at all.

```c
#include <stdio.h>
#include <stdarg.h>

// C23: no named parameter, and va_start takes only the va_list.
// Reads ints until it sees a 0 sentinel.
static long sum_until_zero(...) {
    va_list ap;
    va_start(ap);
    long total = 0;
    for (;;) {
        int v = va_arg(ap, int);
        if (v == 0) break;            // the sentinel ends the walk
        total += v;
    }
    va_end(ap);
    return total;
}

int main(void) {
    printf("%ld\n", sum_until_zero(4, 8, 15, 16, 0));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra va23.c -o va23 && ./va23
43
```

4 + 8 + 15 + 16 is 43, and the trailing `0` stops the walk. Before C23 this function
needed a named first parameter and `va_start(ap, that_name)`, and now `va_start(ap)`
on its own is enough. The sentinel has a cost. Forget it at the call, and the loop
reads past the arguments into undefined behavior.

## Arguments are promoted, so read the promoted type

The arguments passed through `...` undergo the *default argument promotions*. A
`char` or `short` becomes an `int`, and, most importantly, a `float` becomes a
`double`. So the type you give `va_arg` must be the promoted type. Reading a `float`
as `float` is undefined, and you must read it as `double`:

```c
static double avg_bad(int n, ...) {
    va_list ap; va_start(ap, n);
    double total = 0;
    for (int i = 0; i < n; i++)
        total += va_arg(ap, float);   // wrong: a float arrives as a double
    va_end(ap);
    return total / n;
}
```

GCC warns at compile time, and the code it generates traps at run time:

```console
$ gcc -std=c23 -Wall -Wextra vaf.c -o vaf
In file included from vaf.c:2:
vaf.c: In function 'avg_bad':
vaf.c:8:29: warning: 'float' is promoted to 'double' when passed through '...'
    8 |         total += va_arg(ap, float);   // wrong: a float arrives as a double
      |                             ^
vaf.c:8:29: note: (so you should pass 'double' not 'float' to 'va_arg')
vaf.c:8:29: note: if this code is reached, the program will abort
$ ./vaf
Illegal instruction
```

The first line says the warning comes through a header, because `va_arg` is a macro
from `<stdarg.h>`, included on line 2. The compiler does more than warn. It replaces
the read with a trap instruction, and the program dies when it reaches it. On x86-64
the trap is an illegal instruction, as here. On an Arm machine the shell reports
`Trace/breakpoint trap` instead, and in the sandbox's zsh terminal the message is
zsh's own wording, such as `illegal hardware instruction  ./vaf`. The lessons show
crash messages the way `sh` prints them. Read the promoted type instead, `double`, and
the program works:

```c
static double avg(int n, ...) {
    va_list ap; va_start(ap, n);
    double total = 0;
    for (int i = 0; i < n; i++)
        total += va_arg(ap, double);
    va_end(ap);
    return total / n;
}
```

```console
$ gcc -std=c23 -Wall -Wextra vag.c -o vag && ./vag
2.00
```

`va_arg` has no way to check the type against what was passed, so this is a contract
you keep by hand. Read `int` for small integer arguments, `double` for floating-point
ones, and in general the promoted type of whatever the caller sent.

```quiz
id: va-count
question: "Why must a variadic function be told how many arguments it received (by a count or a sentinel)?"
options:
  - text: "The language records neither the number of extra arguments nor their types, so the callee has no other way to know when to stop"
    correct: true
    why: "`...` discards that information, so the convention is the only source of the count."
  - text: "Because va_arg returns a special end-of-list value after the last argument"
    why: "`va_arg` does not detect the end. Reading past the last argument is undefined behavior, and nothing signals it."
  - text: "Because va_list stores its own length that you must read first"
    why: A `va_list` is only a cursor, and it carries no length.
  - text: "Only when the arguments are of different types, because same-type calls stop on their own"
    why: Nothing stops the walk on its own, whatever the types, so a count or sentinel is always needed.
explain: "The `...` throws away how many arguments there are and what they are. The callee learns the count only from a convention you supply, a leading count or a sentinel value at the end."
```

```quiz
id: va-float
question: "A variadic function is called with `avg(2, 1.5f, 2.5f)`. How must the body read each value with va_arg?"
options:
  - text: "As `double`, because a float is promoted to double when passed through `...`"
    correct: true
    why: The default argument promotions turn float into double, so the promoted type is what arrives.
  - text: "As `float`, matching the `f` suffix at the call"
    why: The float is promoted to double on the way, so reading it as float is undefined and may trap.
  - text: "As `int`, since va_arg always reads integers"
    why: "`va_arg` reads whatever type you name, and the values here are floating-point, promoted to double."
  - text: "As `long double`, to be safe"
    why: Promotion makes a float into a double, not a long double, and reading the wrong type is undefined.
explain: "Through `...`, a float is promoted to double. `va_arg(ap, double)` reads it correctly, while `va_arg(ap, float)` is undefined, and GCC even traps it."
```

## Write a variadic reducer

A small reducer over a run of integers is the simplest useful variadic function, with
a count, a loop and `va_arg`.

```task
id: vmax
title: Largest of n integers
goal: |
  In `~/lab/expressions-control-and-functions/varargs`, finish `vmax(int n, ...)` in
  `varargs.c` so it returns the largest of its `n` integer arguments. Assume `n` is at
  least 1. Walk the arguments with `<stdarg.h>`.
hints:
  - "Read the first of the `n` values as the running maximum, then compare the rest."
  - "`va_arg(ap, int)` reads one argument and advances, so call it exactly `n` times."
  - "Pair every `va_start` with a `va_end`."
folder: /home/learner/lab/expressions-control-and-functions/varargs
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/varargs
  cd /home/learner/lab/expressions-control-and-functions/varargs
  [ -f varargs.h ] || cat > varargs.h <<'H'
  int vmax(int n, ...);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "varargs.h"
  int main(void) { printf("%d\n", vmax(4, 3, 9, 2, 7)); return 0; }
  M
  [ -f varargs.c ] || cat > varargs.c <<'C'
  #include <stdarg.h>
  #include "varargs.h"
  int vmax(int n, ...) {
      (void)n;
      return 0;   /* TODO: walk the arguments and return the largest */
  }
  C
checks:
  - name: vmax returns the largest argument
    run: |
      cy-test /home/learner/lab/expressions-control-and-functions/varargs <<'T'
      #include <cy/assert.h>
      #include "varargs.h"
      CY_TEST(largest) {
          CY_ASSERT_EQ(vmax(4, 3, 9, 2, 7), 9);
          CY_ASSERT_EQ(vmax(1, 42), 42);
          CY_ASSERT_EQ(vmax(3, -5, -2, -9), -2);
          CY_ASSERT_EQ(vmax(2, 100, 100), 100);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/varargs
  cat > varargs.c <<'C'
  #include <stdarg.h>
  #include "varargs.h"
  int vmax(int n, ...) {
      va_list ap;
      va_start(ap, n);
      int best = va_arg(ap, int);
      for (int i = 1; i < n; i++) {
          int v = va_arg(ap, int);
          if (v > best) best = v;
      }
      va_end(ap);
      return best;
  }
  C
  cy-build .
```

````mistakes
A count that does not match the arguments is undefined behavior that the compiler
cannot see. The types line up, so nothing warns, and the function walks off the end:

```console
$ gcc -std=c23 -Wall -Wextra over.c -o over && ./over
-1126316356
```

The program calls `sum(4, 10, 20, 30)`, which claims four arguments but passes three.
The fourth `va_arg` reads whatever bytes happen to sit past the last argument, so the
total is garbage, here a large negative number instead of 60, and a different one on
another machine. Nothing warns, because the types match. The count was the only thing
wrong, and the compiler cannot see it. The count must match the arguments exactly, on
every call.
````
