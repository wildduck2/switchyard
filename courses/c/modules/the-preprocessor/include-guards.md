---
id: include-guards
title: Headers and include guards
summary: See what breaks when a header is included twice, wrap it in an include guard so it is safe to include again, and learn what belongs in a header versus a .c file.
minutes: 16
objectives:
  - Reproduce the error a header causes when it is included twice in one translation unit
  - Write an include guard, and know what #pragma once does instead
  - Decide what goes in a header (declarations, types, macros) and what must not
sources:
  - title: "cppreference: Source file inclusion"
    url: https://en.cppreference.com/w/c/preprocessor/include
  - title: "Effective C, 2nd edition (Seacord)"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "N3220 (C23 working draft): 6.10.2 Source file inclusion"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "GCC: Once-Only Headers"
    url: https://gcc.gnu.org/onlinedocs/cpp/Once-Only-Headers.html
    kind: docs
    note: The include-guard idiom and the #pragma once alternative, with the tradeoffs.
---

`#include "file.h"` is the preprocessor pasting a file's text where the directive stands,
nothing more. That is why a header is only text, and why including the same header twice
pastes its text twice. For a header that only declares things, pasting twice is usually
harmless. For one that defines a type, it can be a redefinition, and the compiler rejects
it. A real program's headers include each other, so a single `#include` in your `.c` can
pull one header in by two paths without your knowing. An *include guard* makes a header
paste its body at most once per translation unit, and it is the first thing every header
you write should have.

## What a double include breaks

Here is a small header, `packet.h`, that defines a `packet` type and a limit. It looks
fine:

```c
typedef struct {
    unsigned short port;
    unsigned int   len;
} packet;

#define PACKET_MAX_LEN 1500
```

A second header builds on it and includes it. This is `session.h`:

```c
#include "packet.h"

typedef struct {
    packet last;
} session;
```

`session.h` already pulls in `packet.h`, but a `main.c` that uses both types includes
both headers:

```c
#include <stdio.h>
#include "packet.h"
#include "session.h"

int main(void) {
    session s = { .last = { .port = 443, .len = 20 } };
    printf("port %u, max %d\n", s.last.port, PACKET_MAX_LEN);
    return 0;
}
```

`packet.h`'s text lands twice, once from the direct `#include "packet.h"` on line 2 and
once from inside `session.h` on line 3. The `typedef` appears twice, and two `typedef`s of
two distinct anonymous structs are a conflict:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
In file included from session.h:1,
                 from main.c:3:
packet.h:4:3: error: conflicting types for 'packet'; have 'struct <anonymous>'
    4 | } packet;
      |   ^~~~~~
In file included from main.c:2:
packet.h:4:3: note: previous declaration of 'packet' with type 'packet'
    4 | } packet;
      |   ^~~~~~
```

Read the `In file included from` lines. The error's copy came through `session.h` from
`main.c:3`, and the earlier one came straight from `main.c:2`. The compiler is telling you
the same header arrived twice. C23 accepts a second identical definition of a tagged
struct, so `typedef struct packet { ... } packet;` twice would compile. An anonymous struct
like this one is a new type each time, though, so its two typedefs conflict, and C17
rejects even the tagged version. The guard is the fix in every edition.

## The include guard

The fix is to wrap the header's body so that the first include defines a marker macro and
every later include, seeing the marker, skips the body. The guarded `packet.h`:

```c
#ifndef PACKET_H
#define PACKET_H

typedef struct {
    unsigned short port;
    unsigned int   len;
} packet;

#define PACKET_MAX_LEN 1500

#endif /* PACKET_H */
```

The first time `packet.h` is included, `PACKET_H` is not defined, so the `#ifndef` branch
is kept, and it defines `PACKET_H` and the body. The second time, `PACKET_H` is already
defined, so the whole body between `#ifndef` and `#endif` is dropped. The program compiles
and runs:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
port 443, max 1500
```

You can see the guard working in the preprocessed output, where the type is pasted once,
no matter how many times the header is included:

```console
$ gcc -E main.c | grep -c "} packet;"
1
```

Pick a guard macro that cannot collide with another header's. The file name in upper case
with the dot turned into an underscore, like `PACKET_H`, is the usual convention. The guard
is three lines of boilerplate, and a header without one is a build break waiting for the
day two include paths cross.

Most compilers also accept `#pragma once` as a single line at the top of a header, which
does the same job by file identity instead of a macro:

```c
#pragma once
```

It is shorter and cannot suffer a name collision, but it is not in the C standard, though
GCC, Clang and MSVC all support it. It also relies on the compiler recognizing the same
file, which can go wrong with copies of one header in two directories or on some network
file systems. The `#ifndef` guard is standard and always works, so this course uses it, but
`#pragma once` is common and worth recognizing.

```quiz
id: guard-mechanism
question: "A header guarded with `#ifndef SX_H` / `#define SX_H` / ... / `#endif` is included three times in one `.c` file. How many times is its body compiled?"
options:
  - text: "Once, because the first include defines `SX_H`, and the later two find it defined and skip the body."
    correct: true
    why: "The guard macro is defined on the first pass, so every later include takes the empty `#ifndef` branch."
  - text: "Three times, because `#include` always pastes the text."
    why: "It does paste the text, but the guard's `#ifndef` then drops the body on the second and third passes."
  - text: "Zero times, because the guard blocks the first include too."
    why: "On the first include `SX_H` is not yet defined, so the body is kept that once."
  - text: "Twice, because a guard allows one duplicate."
    why: "The body compiles exactly once, and every include after the first is skipped."
explain: "The first include defines the guard macro and compiles the body, and the `#ifndef` makes every later include in the same translation unit expand to nothing."
```

## What belongs in a header

A header is text shared by many `.c` files, so put in it only what every includer may
safely repeat. That means type definitions such as `struct`, `union`, `enum` and `typedef`,
macros, and *declarations* of functions and of `extern` variables, the promises that
something exists elsewhere. Keep *definitions* with external linkage out. A function body
that is neither `static` nor `inline`, or a global variable's definition, in a header gets
compiled into every `.c` that includes it, and the linker then sees the same symbol defined
many times. The next module, on program structure and linkage, is about that boundary. For
now the rule of thumb is that a header says what exists, and a `.c` says what it is.

```quiz
id: header-contents
question: Which of these is safe to put in a header included by several .c files?
options:
  - text: "`int next_id(void);`, a function declaration, which only promises the function exists."
    correct: true
    why: "A declaration can appear in every translation unit, and the one definition lives in a single .c file."
  - text: "`int next_id(void) { return ++counter; }`, the full function definition."
    why: "A non-inline definition in a header is compiled into every includer, and the linker sees duplicate symbols."
  - text: "`int counter = 0;`, a global variable definition."
    why: "This defines the variable in every includer. It belongs in one .c, with an `extern` declaration in the header."
  - text: "A `main` function for the program."
    why: "`main` is a single definition for the whole program, and a header would copy it into every .c."
explain: "Headers hold declarations, type definitions and macros, things safe to repeat. Definitions with external linkage belong in exactly one .c, or the linker reports the symbol defined more than once."
```

## Make a header safe to include twice

```task
id: guard-a-header
title: Guard a header so the project builds
goal: |
  The project in `~/lab/the-preprocessor/headers` has `packet.h`, with a `packet` type and
  a macro, `session.h`, which includes `packet.h`, and `main.c`, which includes both. As
  shipped, `packet.h` has no include guard, so its `typedef` is compiled twice and the
  build fails. Add an `#ifndef`/`#define`/`#endif` include guard around the body of
  `packet.h` so the project builds clean. Change only `packet.h`.
hints:
  - "Wrap the whole body, with `#ifndef PACKET_H` and `#define PACKET_H` at the top and `#endif` at the bottom."
  - "The guard macro only has to be unique, and `PACKET_H` from the file name is the convention."
  - "Do not edit `session.h` or `main.c`. The double include is legitimate, and the guard is what makes it safe."
folder: /home/learner/lab/the-preprocessor/headers
setup: |
  mkdir -p /home/learner/lab/the-preprocessor/headers
  cd /home/learner/lab/the-preprocessor/headers
  [ -f packet.h ] || cat > packet.h <<'H'
  typedef struct {
      unsigned short port;
      unsigned int   len;
  } packet;

  #define PACKET_MAX_LEN 1500
  H
  [ -f session.h ] || cat > session.h <<'H'
  #include "packet.h"

  typedef struct {
      packet last;
  } session;
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "packet.h"
  #include "session.h"

  int main(void) {
      session s = { .last = { .port = 443, .len = 20 } };
      printf("port %u, max %d\n", s.last.port, PACKET_MAX_LEN);
      return 0;
  }
  M
checks:
  - name: the project builds clean once the header is guarded
    run: cy-build /home/learner/lab/the-preprocessor/headers
    expect: ok
solution: |
  cd /home/learner/lab/the-preprocessor/headers
  cat > packet.h <<'H'
  #ifndef PACKET_H
  #define PACKET_H

  typedef struct {
      unsigned short port;
      unsigned int   len;
  } packet;

  #define PACKET_MAX_LEN 1500

  #endif /* PACKET_H */
  H
  cy-build /home/learner/lab/the-preprocessor/headers
```

````mistakes
A guard protects against a double include, but it does not fix a header that includes
itself through a cycle, where two headers include each other. The first is `a.h`:

```c
#ifndef A_H
#define A_H

#include "b.h"

typedef struct a_handle {
    b_handle *child;
} a_handle;

#endif
```

The second is `b.h`:

```c
#ifndef B_H
#define B_H

#include "a.h"

typedef struct b_handle {
    a_handle *peer;
} b_handle;

#endif
```

The guards stop the recursion, because the second visit finds the macro defined and skips
the body. But a type is not yet defined when the other header needs it, as building this
`main.c` shows:

```c
#include "a.h"

int main(void) {
    a_handle a = {0};
    return a.child != nullptr;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
In file included from a.h:4,
                 from main.c:1:
b.h:7:5: error: unknown type name 'a_handle'
    7 |     a_handle *peer;
      |     ^~~~~~~~
```

`main.c` includes `a.h`, which includes `b.h`, whose own `#include "a.h"` finds the guard
macro already set and expands to nothing, so `b.h` reaches `a_handle` before `a.h` has
defined it. The guards did their job, so this is not an infinite loop. It is an ordering
problem the guard cannot solve. When two types refer to each other, break the cycle with a
*forward declaration*. In `b.h`, replace `#include "a.h"` with
`typedef struct a_handle a_handle;`, which names the type without defining it, and the
program builds. A header should include only what its own declarations need, and should
prefer a forward declaration to an `#include` whenever it needs only a pointer to the other
type.
````
