---
id: declarations-and-definitions
title: Declarations and definitions
summary: "A declaration promises a name exists; a definition provides it. C lets any number of declarations but demands exactly one definition, and the linker enforces that rule with two errors worth recognising."
minutes: 15
objectives:
  - Tell a declaration from a definition for both functions and variables
  - State the one-definition rule and recognise the linker errors that enforce it
  - Share a variable across units with a single extern declaration and one definition
sources:
  - title: "cppreference: Declarations"
    url: https://en.cppreference.com/w/c/language/declarations
  - title: "cppreference: extern storage-class specifier"
    url: https://en.cppreference.com/w/c/language/storage_duration
  - title: "N3220: the C23 working draft"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
    kind: book
    note: Chapter on the structure of a program covers declarations, definitions and linkage together.
---

The last lesson showed a `U` symbol matched to a `T`. Those two letters are the linker's
view of a distinction C makes everywhere: a **declaration** says a name exists and gives
its type, and a **definition** is the declaration that also brings the thing into being,
a function's body or a variable's storage. You can declare a name as many times as you
like, in as many units as you like. You may define it exactly once in the whole program.
That is the **one-definition rule**, and the two ways to break it are among the most
common link errors in C.

## Declaration or definition

For a function, the difference is a body. A **prototype** ending in a semicolon is a
declaration; the same thing with `{ ... }` is a definition:

```c
int max_retries(void);                 // declaration: a promise
int max_retries(void) { return 5; }    // definition: the body exists here
```

For a variable at file scope, the plain form both declares and defines (it reserves
storage), and the keyword **extern** turns it into a declaration only, a reference to
storage that lives somewhere else:

```c
int g_verbosity = 2;      // definition: reserves and initialises storage
extern int g_verbosity;   // declaration: storage is defined in some other unit
```

A header is included into many units, so a header should hold *declarations*: prototypes
and `extern` variable declarations. The moment a header holds a definition, every unit
that includes it gets its own copy, and the one-definition rule is broken the instant two
of them are linked. This lesson shows both failures, because reading them is how you
diagnose them.

## Breaking the rule: two definitions

Suppose two units each define the same function. A config unit and a retry unit both
decide they own `max_retries`:

```c
// config.c
#include "limits.h"
int max_retries(void) { return 5; }

// retry.c
#include "limits.h"
int max_retries(void) { return 3; }
```

Each compiles cleanly on its own, because each is a complete, valid unit. The rule is
about the *program*, so the error waits for the linker:

```console
$ gcc -std=c23 -Wall -Wextra main.c config.c retry.c -o app
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccGlYGVo.o: in function `max_retries':
retry.c:(.text+0x0): multiple definition of `max_retries'; /tmp/ccTNrZwB.o:config.c:(.text+0x0): first defined here
collect2: error: ld returned 1 exit status
```

`multiple definition` is the linker telling you two units both supplied `max_retries`,
and it names both: the one it tripped over (`retry.c`) and the one it had already
(`config.c`). Clang reaches the same linker, so the message is the same but for the
driver's last line:

```console
$ clang -std=c23 -Wall -Wextra main.c config.c retry.c -o app
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/retry-5aa8d2.o: in function `max_retries':
retry.c:(.text+0x0): multiple definition of `max_retries'; /tmp/config-df4b9d.o:config.c:(.text+0x0): first defined here
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

## The quiet version: a definition in a header

You rarely write the same function twice on purpose. The real way the rule gets broken
is a header with a definition in it, included by two units. Put a bare `int g_verbosity;`
in a header, because it looks like a declaration:

```c
// bad.h, included by a.c and b.c
int g_verbosity;
```

At file scope, `int g_verbosity;` with no `extern` and no initialiser is a **tentative
definition**: if nothing else defines the variable, this becomes its definition. Two
units each include the header, so two units each define it, and under the default linking
rules that collides:

```console
$ gcc -std=c23 -Wall -Wextra a.c b.c -o bad
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccpIOris.o:(.bss+0x0): multiple definition of `g_verbosity'; /tmp/ccYzRZWh.o:(.bss+0x0): first defined here
collect2: error: ld returned 1 exit status
```

Same error, same cause: two definitions of one name. The header should have declared the
variable with `extern` and left the single definition to one `.c` file.

## Sharing a variable the right way

Here is the shape that obeys the rule. The header *declares* with `extern`:

```c
// config.h
extern int g_verbosity;   /* declaration: no storage here */
void log_line(const char *msg);
```

Exactly one unit *defines* the variable, reserving its storage:

```c
// config.c
#include <stdio.h>
#include "config.h"

int g_verbosity = 2;      /* the one definition: storage lives here */

void log_line(const char *msg) {
    if (g_verbosity > 0) printf("[log] %s\n", msg);
}
```

Any other unit includes the header, sees the `extern` declaration, and uses the shared
variable:

```c
// main.c
#include "config.h"

int main(void) {
    g_verbosity = 1;
    log_line("starting up");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c config.c -o app
$ ./app
[log] starting up
```

`nm` shows the two halves: `config.o` defines the data (`D`), and `main.o` leaves it
undefined (`U`) for the linker to fill in, exactly as a function would be:

```console
$ nm config.o | grep verbos
0000000000000000 D g_verbosity
$ nm main.o | grep verbos
                 U g_verbosity
```

One definition, many declarations. The `D` is the definition; every `U` is a unit
borrowing it.

```quiz
id: decl-vs-def
question: "At file scope, which of these is a definition rather than only a declaration?"
options:
  - text: "`int frame_count = 0;`"
    correct: true
    why: A file-scope variable with an initialiser reserves storage, so it is a definition.
  - text: "`extern int frame_count;`"
    why: "`extern` with no initialiser is a pure declaration: it names storage defined elsewhere."
  - text: "`int parse_frame(const char *buf);`"
    why: A prototype ending in a semicolon declares a function; it has no body, so it is not a definition.
  - text: "`void reset_frames(void);`"
    why: "Another prototype: a promise that the function exists, defined in some unit."
explain: "A definition brings the thing into being: a variable's storage or a function's body. `int frame_count = 0;` reserves storage; the others only promise a name."
```

```quiz
id: header-definition-trace
question: "A header contains `int shared;` (no `extern`) and is included by two `.c` files that are then linked together. What happens?"
options:
  - text: "A linker error: `multiple definition of 'shared'`, because each unit tentatively defines it."
    correct: true
    why: "`int shared;` at file scope is a tentative definition; two units including it give two definitions, which collide at link time."
  - text: It compiles and links fine, sharing one variable, because they include the same header.
    why: Including the same text in two units makes two separate definitions, not one shared object; the right form is `extern` in the header.
  - text: A compile error in each `.c` file, on the include line.
    why: Each unit compiles cleanly; the rule is about the whole program, so the error is at the linker.
  - text: Only a warning; the linker keeps the first definition.
    why: Under the default (`-fno-common`) linking this is a hard error, not a warning.
explain: "A bare `int shared;` in a header is a tentative definition copied into every unit. Declare it `extern` in the header and define it once in a single `.c`."
```

## Fix a broken structure

```task
id: extern-global
title: Share one counter across two units
goal: |
  In `~/lab/program-structure-and-linkage/budget`, a `budget` module tracks a spending
  limit in a global `g_budget`, but it does not build: the header `budget.h` *defines*
  the variable instead of declaring it, so `main.c` and `budget.c` each get a copy and
  the link fails with `multiple definition`.

  Fix the structure so there is one declaration and one definition:

  - `budget.h` should *declare* the variable with `extern int g_budget;` and declare
    `int spend(int amount);`
  - `budget.c` should hold the one definition, `int g_budget = 0;`, and define `spend`
    to subtract `amount` from `g_budget` and return the new `g_budget`.

  `main.c` sets `g_budget = 100`, calls `spend(30)` then `spend(20)`, and prints exactly:

  ```
  remaining 50
  ```

  Build with `gcc main.c budget.c -o budget`.
hints:
  - "A header shared by many units holds declarations. `extern int g_budget;` declares; `int g_budget = 0;` in the `.c` defines."
  - "`spend` should update the shared `g_budget` and return it, so repeated calls keep subtracting."
folder: /home/learner/lab/program-structure-and-linkage/budget
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/budget
  cd /home/learner/lab/program-structure-and-linkage/budget
  [ -f budget.h ] || cat > budget.h <<'C'
  int g_budget;              /* WRONG: a definition in a header */
  int spend(int amount);
  C
  [ -f budget.c ] || cat > budget.c <<'C'
  #include "budget.h"

  int spend(int amount) {
      g_budget = g_budget - amount;
      return g_budget;
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "budget.h"

  int main(void) {
      g_budget = 100;
      spend(30);
      printf("remaining %d\n", spend(20));
      return 0;
  }
  C
checks:
  - name: the program links and prints the remaining budget
    run: cy-run /home/learner/lab/program-structure-and-linkage/budget
    expect: remaining 50
  - name: spend updates the shared budget across calls
    run: |
      cy-test /home/learner/lab/program-structure-and-linkage/budget <<'C'
      #include <cy/assert.h>
      #include "budget.h"

      CY_TEST(spending) {
          g_budget = 100;
          CY_ASSERT_EQ(spend(30), 70);
          CY_ASSERT_EQ(spend(20), 50);
          CY_ASSERT_EQ(spend(50), 0);
      }
      C
    expect: ok
solution: |
  cd /home/learner/lab/program-structure-and-linkage/budget
  cat > budget.h <<'C'
  extern int g_budget;       /* declaration: storage lives in budget.c */
  int spend(int amount);
  C
  cat > budget.c <<'C'
  #include "budget.h"

  int g_budget = 0;          /* the one definition */

  int spend(int amount) {
      g_budget = g_budget - amount;
      return g_budget;
  }
  C
  gcc main.c budget.c -o budget
  ./budget
```

````mistakes
There is a sibling of the two-definition error: declaring a name and never defining it.
Declare `spend` in the header, call it from `main.c`, and forget to compile `budget.c`:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o budget
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccVSuUo6.o: in function `main':
main.c:(.text+0xe): undefined reference to `spend'
collect2: error: ld returned 1 exit status
```

`undefined reference` is the opposite complaint from `multiple definition`: zero
definitions instead of two. The compiler was satisfied, because the prototype is a valid
declaration; the linker then found no `T` to match the `U`. The two errors bracket the
one-definition rule. Too many definitions gives `multiple definition`; too few gives
`undefined reference`; exactly one links.
````
