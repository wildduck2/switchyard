---
id: functions-and-prototypes
title: Functions and prototypes
summary: "A prototype is the compiler's contract for a call it has not yet seen. C23 makes two old mistakes impossible: an empty () now means (void), and calling an undeclared function is an error. Recursion and static locals round out what a single function can do."
minutes: 16
objectives:
  - Declare a function with a prototype, and know that () now means (void) in C23
  - Write a recursive function and reason about its base case
  - Keep state across calls with a static local, initialized once
sources:
  - title: "Modern C, 3rd edition: Functions"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "Function declarations"
    url: https://en.cppreference.com/w/c/language/function_declaration
  - title: "N3220 (C23 working draft)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Storage-class specifiers: static"
    url: https://en.cppreference.com/w/c/language/storage_duration
    kind: reference
    note: What static means on a local (lifetime) versus on a function (linkage), and when the initializer runs.
---

A function you call must be *declared* before the call, so the compiler knows how
many arguments it takes, of what types, and what it returns. That declaration is a
**prototype**: the function's signature with no body, ending in a semicolon. The
definition supplies the body. Often they are the same text with `;` versus `{...}`.
C23 tightened two rules here that tripped up C for decades, and both tighten in your
favor: an empty parameter list `()` now means "no parameters", and calling a function
the compiler has never heard of is an error, not a guess.

## A prototype is a contract

Put the prototype before `main`, the definition after, and `main` can call forward to
code defined later in the file:

```c
#include <stdio.h>

unsigned gcd(unsigned a, unsigned b);     // prototype: the contract

int main(void) {
    printf("gcd(48,36)=%u\n", gcd(48, 36));
    return 0;
}

unsigned gcd(unsigned a, unsigned b) {    // definition: the body
    if (b == 0) return a;
    return gcd(b, a % b);
}
```

The prototype tells the compiler that `gcd` takes two `unsigned` values and returns
one, so it can check the call in `main` even though the body appears below. The
parameter *names* in a prototype are optional and ignored, `unsigned gcd(unsigned,
unsigned);` says the same thing; names are kept because they document the order.

## () means (void) now

For most of C's life, `int f()` and `int f(void)` meant different things. `f(void)`
took no arguments; `f()` meant "an unspecified number of arguments of unknown type",
a hole that turned off argument checking entirely. C23 closed the hole: an empty `()`
now means exactly `(void)`. A function declared with `()` takes no arguments, and
passing one is an error the compiler catches.

```c
#include <stdio.h>
int ping();                     // in C23 this means (void): takes nothing
int ping(void) { return 42; }
int main(void) {
    printf("%d\n", ping(7));    // passing an argument is now an error
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra proto.c -o proto
proto.c: In function 'main':
proto.c:5:20: error: too many arguments to function 'ping'; expected 0, have 1
    5 |     printf("%d\n", ping(7));   // passing an argument is now an error
      |                    ^~~~ ~
proto.c:3:5: note: declared here
    3 | int ping(void) { return 42; }
      |     ^~~~
```

```console
$ clang -std=c23 -Wall -Wextra proto.c -o proto
proto.c:5:25: error: too many arguments to function call, expected 0, have 1
    5 |     printf("%d\n", ping(7));   // passing an argument is now an error
      |                    ~~~~ ^
1 error generated.
```

Both compilers reject the call. Under the old rules `ping()` would have accepted the
`7` silently. You should still *write* `(void)` yourself: it reads as deliberate, and
it keeps meaning the same thing if the code is ever compiled as older C. But you no
longer have to fear a bare `()` the way C programmers once did.

## Recursion needs a base case

A function may call itself. The `gcd` above is recursive: `gcd(a, b)` reduces to
`gcd(b, a % b)` until `b` is 0, at which point `a` is the answer and the recursion
stops. The stopping condition is the **base case**, and without one the calls never
end and the program overflows its stack. Each call gets its own copy of the
parameters and locals, so the intermediate values do not clash.

## Static locals remember

An ordinary local is created fresh each time the function is entered and destroyed
when it returns. A local marked **`static`** is different: it lives for the whole
program, and its initializer runs *once*, the first time control reaches it. The
value survives from one call to the next. That is how a function keeps a counter
without a global that everything else can see.

```c
#include <stdio.h>

static unsigned gcd(unsigned a, unsigned b) {
    if (b == 0) return a;
    return gcd(b, a % b);
}

static unsigned next_id(void) {
    static unsigned n = 0;        // initialized once, survives across calls
    return ++n;
}

int main(void) {
    printf("gcd(48,36)=%u\n", gcd(48, 36));
    unsigned a = next_id();
    unsigned b = next_id();
    unsigned c = next_id();
    printf("ids: %u %u %u\n", a, b, c);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra rec.c -o rec && ./rec
gcd(48,36)=12
ids: 1 2 3
```

`next_id` returns 1, then 2, then 3: `n` is not reset on each call, because `static`
gave it the program's lifetime. (The three calls are on separate lines on purpose,
last lesson showed that evaluating them as three arguments to one `printf` would leave
their order up to the compiler.) The word `static` is doing a second, unrelated job on
`gcd` and `next_id` themselves: on a function it means "private to this file", which
a later module covers. On a *local*, it means this lifetime change.

```warning A static local is shared state
Because a static local keeps its value across calls, two calls are not independent,
and in a threaded program two threads touch the same `n`. A static local is a small
global in disguise; use it when you mean persistence, not as a convenience.
```

```quiz
id: empty-parens
question: "In C23, `int read_byte();` declares a function that takes what?"
options:
  - text: "No arguments, the same as `int read_byte(void);`"
    correct: true
    why: C23 makes an empty parameter list mean `(void)`.
  - text: "Any number of arguments of any type, unchecked"
    why: That was the pre-C23 meaning of `()`, the hole C23 closed.
  - text: "Exactly one `int` argument"
    why: An empty list means no parameters, not one; a single `int` would be written `(int)`.
  - text: "It is a syntax error without `void`"
    why: "`()` is legal; it simply now means `(void)`."
explain: "C23 redefined an empty `()` to mean `(void)`. `int read_byte();` takes no arguments, and passing one is an error."
```

```quiz
id: static-local-trace
question: "`static int tick(void){ static int n = 10; return n++; }` called three times returns what?"
options:
  - text: "10, 11, 12"
    correct: true
    why: "`n` is initialized to 10 once; `n++` returns the current value then increments, so 10, 11, 12."
  - text: "10, 10, 10"
    why: The initializer runs only on the first call, so `n` is not reset to 10 each time.
  - text: "11, 12, 13"
    why: "`n++` is post-increment: it returns `n` before adding, so the first result is 10, not 11."
  - text: "12, 11, 10"
    why: Each call increments `n`, so the values rise; there is no counting down.
explain: "A static local is initialized once. `n` starts at 10, and `n++` yields the value then increments: 10, 11, 12 across the three calls."
```

## Give each record a fresh id

A table that stores records needs to stamp each new one with a unique, increasing id.
A static local is exactly the tool: one counter, private to the function, remembered
between calls.

```task
id: id-generator
title: Hand out increasing ids
goal: |
  In `~/lab/expressions-control-and-functions/ids`, finish `next_id()` in `ids.c` so
  the first call returns 1, the next 2, and so on, increasing by one each call and
  never repeating. Also finish `reset_ids()` so the next id after it is 1 again. Keep
  the counter in a static local, not a file-scope global.
hints:
  - "A `static unsigned` local keeps its value between calls and is initialized once."
  - "`return ++n;` increments first, so the first call returns 1."
  - "`reset_ids` sets that same counter back to 0."
folder: /home/learner/lab/expressions-control-and-functions/ids
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/ids
  cd /home/learner/lab/expressions-control-and-functions/ids
  [ -f ids.h ] || cat > ids.h <<'H'
  unsigned next_id(void);
  void reset_ids(void);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "ids.h"
  int main(void) {
      printf("%u %u %u\n", next_id(), next_id(), next_id());
      return 0;
  }
  M
  [ -f ids.c ] || cat > ids.c <<'C'
  #include "ids.h"
  unsigned next_id(void) {
      return 0;        /* TODO: hand out 1, 2, 3, ... */
  }
  void reset_ids(void) {
      /* TODO: start again from 1 */
  }
  C
checks:
  - name: ids increase by one and reset returns to 1
    run: |
      cy-test /home/learner/lab/expressions-control-and-functions/ids <<'T'
      #include <cy/assert.h>
      #include "ids.h"
      CY_TEST(sequence) {
          CY_ASSERT_EQ(next_id(), 1);
          CY_ASSERT_EQ(next_id(), 2);
          CY_ASSERT_EQ(next_id(), 3);
          reset_ids();
          CY_ASSERT_EQ(next_id(), 1);
          CY_ASSERT_EQ(next_id(), 2);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/ids
  cat > ids.c <<'C'
  #include "ids.h"
  static unsigned counter = 0;
  unsigned next_id(void) {
      return ++counter;
  }
  void reset_ids(void) {
      counter = 0;
  }
  C
  cy-build .
```

````mistakes
C23 removed implicit function declarations: if the compiler reaches a call before it
has seen a declaration, it is an error, not a guess at the signature. Define or
declare the function first.

```console
$ gcc -std=c23 -Wall -Wextra noproto.c -o noproto
noproto.c: In function 'main':
noproto.c:3:13: error: implicit declaration of function 'gcd' [-Wimplicit-function-declaration]
    3 |     int g = gcd(48, 36);        // gcd is not declared yet
      |             ^~~
```

```console
$ clang -std=c23 -Wall -Wextra noproto.c -o noproto
noproto.c:3:13: error: use of undeclared identifier 'gcd'
    3 |     int g = gcd(48, 36);        // gcd is not declared yet
      |             ^~~
1 error generated.
```

GCC still calls it an "implicit declaration"; Clang calls `gcd` an "undeclared
identifier". Either way it no longer compiles. Put a prototype above `main`, or move
the definition above the call, so the contract is in scope when the call is checked.
````
