---
id: extern-and-static
title: extern and static linkage
summary: "Every name at file scope has a linkage: external and shared across the program, or internal and private to one unit. static makes a name file-local, and a static local variable keeps its value between calls."
minutes: 15
objectives:
  - Distinguish external linkage from internal linkage at file scope
  - Use static to keep a function or variable private to one translation unit
  - Use a static local variable to keep state across calls to a function
sources:
  - title: "cppreference: Storage-class specifiers"
    url: https://en.cppreference.com/w/c/language/storage_duration
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "nm(1)"
    url: https://man7.org/linux/man-pages/man1/nm.1.html
resources:
  - title: "cppreference: static"
    url: https://en.cppreference.com/w/c/keyword/static
    kind: reference
    note: The two unrelated jobs the one keyword does, file-local linkage and persistent storage.
---

A name defined at file scope has a property the last lesson only hinted at, its
*linkage*, which decides whether other translation units can see it. A function or global
you want to share has *external linkage*, with one definition visible to the whole
program, the `T` and `D` symbols you have been reading. A helper that is nobody's business
outside its own file has *internal linkage*, and the keyword `static` is how you ask for
it. The same keyword does a second, unrelated job on a local variable, and this lesson
covers both, because the single word `static` often causes confusion.

## External and internal linkage

By default, a function or a variable defined at file scope has external linkage. It joins
the one shared namespace the linker builds, where every unit can reach it and where
defining it twice is the `multiple definition` error. Mark it `static`, and it has internal
linkage instead. It exists only inside its own unit, invisible in the linker's shared
namespace, and another unit may define a completely separate name spelled the same way
with no conflict.

An id generator makes the point. Its header, `ids.h`, declares one public function:

```c
unsigned next_id(void);
```

`ids.c` defines it and keeps a private helper to itself:

```c
#include "ids.h"

static unsigned wrap(unsigned n) { return n % 1000; }  /* file-local */

unsigned next_id(void) {
    static unsigned counter = 0;   /* one object, kept across calls */
    counter++;
    return wrap(counter);
}
```

`main.c` happens to have its own helper, also called `wrap`, also `static`:

```c
#include <stdio.h>
#include "ids.h"

static unsigned wrap(unsigned n) { return n + 1; }  /* a different wrap, also file-local */

int main(void) {
    unsigned a = next_id();
    unsigned b = next_id();
    unsigned c = next_id();
    printf("%u %u %u\n", a, b, c);
    printf("local wrap: %u\n", wrap(10));
    return 0;
}
```

Two units, two functions named `wrap`, and the program builds and runs without complaint:

```console
$ gcc -std=c23 -Wall -Wextra main.c ids.c -o ids
$ ./ids
1 2 3
local wrap: 11
```

Because each `wrap` is `static`, neither reaches the shared namespace, so they never
collide. Drop the `static` from both, and you are back to two external definitions of
`wrap` and the `multiple definition` error from the last lesson. Internal linkage is how a
unit keeps its private machinery from leaking into the program and clashing with someone
else's.

## Reading linkage with nm

`nm` shows linkage in the case of the type letter. An uppercase letter is an external
symbol, and a lowercase letter is a local, internal one. Compile `ids.c` and look:

```console
$ gcc -c ids.c
$ nm ids.o
0000000000000000 b counter.0
000000000000002a T next_id
0000000000000000 t wrap
```

`T next_id` is uppercase, so it is external, the one name this unit offers the program.
`t wrap` is lowercase, so it is internal and private to this unit, which is why `main.c`'s
own `wrap` cannot clash with it. And `b counter.0` is the static local variable from inside
`next_id`, sitting in the BSS, the section for zero-initialized data. It is lowercase
because it is local too, and GCC added the `.0` to keep it apart from any other local
named `counter`. A unit's public surface is exactly its uppercase symbols. Everything
lowercase is implementation detail that the linker never shows another unit.

## static on a local: storage that outlives the call

The `counter` in `next_id` used `static` for its second, separate meaning. A normal
local variable is created each time the function runs and destroyed when it returns. A
*static local variable* is created once, before the program starts, and keeps its value
between calls, while still being visible only inside that function. That is why the three
calls to `next_id` returned 1, 2, 3 and not 1, 1, 1. The single `counter` survived from one
call to the next.

The two uses of `static` are unrelated. On a file-scope name it controls linkage, making
it internal instead of external. On a local variable it controls storage duration, making
it last the whole program run instead of one call. The keyword has two meanings, and the
context tells you which job it is doing.

```quiz
id: two-static-helpers
question: "Two `.c` files in one program each define `static int helper(int);`, with different bodies, and are linked together. What happens?"
options:
  - text: "Both link cleanly, because each `helper` has internal linkage, so neither is visible to the other."
    correct: true
    why: "`static` at file scope gives internal linkage, keeping each `helper` private to its own unit."
  - text: "A `multiple definition` error, because two definitions share the name `helper`."
    why: "That is the external case. `static` removes them from the shared namespace, so they do not collide."
  - text: "Only the first `helper` is kept and both units call it."
    why: Each unit calls its own `helper`, and internal linkage keeps them entirely separate.
  - text: "A compile error, because a name may be defined only once in a program."
    why: The one-definition rule applies to external names. Internal ones belong to one unit each and compile and link fine.
explain: "`static` at file scope means internal linkage. Two same-named static functions are two private names, one per unit, and never reach the linker's shared namespace."
```

```quiz
id: static-local-trace
question: "`int tick(void) { static int n = 0; n++; return n; }`. The program calls `tick()` three times. What does the third call return?"
options:
  - text: "3, because the static local `n` is created once and keeps its value between calls."
    correct: true
    why: A static local has storage for the whole program run. It is not reset on each call, so it counts 1, 2, 3.
  - text: "1, because `n` is set to 0 again every time `tick` runs."
    why: That is a plain local. `static` makes the initialisation happen once, not on every call.
  - text: "An indeterminate value, because `n` is never reinitialised."
    why: A static local is initialized once before the program starts, so its value is well defined.
  - text: "3, but only because `n` has external linkage and is shared."
    why: A static local is not shared. It is private to `tick`, and it lasts because of its storage duration, not its linkage.
explain: "A static local is initialised once and keeps its value across calls, so successive calls to `tick` return 1, 2, 3. It is still visible only inside `tick`."
```

## Make a counter that remembers

```task
id: ticket-counter
title: Hand out increasing ticket numbers
goal: |
  In `~/lab/program-structure-and-linkage/tickets`, a `tickets` module should hand out
  increasing numbers, but it is broken. `next_ticket` uses a plain local counter, so it
  returns 1 every time. Fix it as follows.

  - `tickets.h` declares `unsigned next_ticket(void);`
  - `tickets.c` defines `next_ticket` so that successive calls return 1, 2, 3, ... Use a
    `static` local variable so the count survives between calls.

  `main.c` calls `next_ticket` three times into three variables and prints exactly:

  ```
  1 2 3
  ```

  Build with `gcc main.c tickets.c -o tickets`.
hints:
  - "A plain local is recreated on every call. `static unsigned counter = 0;` inside the function is created once and kept."
  - "Increment the counter, then return it, so the first call yields 1."
folder: /home/learner/lab/program-structure-and-linkage/tickets
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/tickets
  cd /home/learner/lab/program-structure-and-linkage/tickets
  [ -f tickets.h ] || cat > tickets.h <<'C'
  unsigned next_ticket(void);
  C
  [ -f tickets.c ] || cat > tickets.c <<'C'
  #include "tickets.h"

  unsigned next_ticket(void) {
      unsigned counter = 0;   /* BUG: resets to 0 on every call */
      counter++;
      return counter;
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "tickets.h"

  int main(void) {
      unsigned a = next_ticket();
      unsigned b = next_ticket();
      unsigned c = next_ticket();
      printf("%u %u %u\n", a, b, c);
      return 0;
  }
  C
checks:
  - name: three calls hand out 1, 2, 3
    run: cy-run /home/learner/lab/program-structure-and-linkage/tickets
    expect: 1 2 3
  - name: the counter keeps rising across many calls
    run: |
      cy-test /home/learner/lab/program-structure-and-linkage/tickets <<'C'
      #include <cy/assert.h>
      #include "tickets.h"

      CY_TEST(rising) {
          CY_ASSERT_EQ(next_ticket(), 1);
          CY_ASSERT_EQ(next_ticket(), 2);
          CY_ASSERT_EQ(next_ticket(), 3);
          CY_ASSERT_EQ(next_ticket(), 4);
      }
      C
    expect: ok
solution: |
  cd /home/learner/lab/program-structure-and-linkage/tickets
  cat > tickets.c <<'C'
  #include "tickets.h"

  unsigned next_ticket(void) {
      static unsigned counter = 0;   /* created once, kept across calls */
      counter++;
      return counter;
  }
  C
  gcc main.c tickets.c -o tickets
  ./tickets
```

````mistakes
A `static` helper is invisible to other units, so trying to borrow one gives an
`undefined reference` and no warning about visibility. This `bad.c` declares `ids.c`'s
static `wrap` and calls it:

```c
#include <stdio.h>

unsigned wrap(unsigned n);   /* ids.c has a wrap, but it is static */

int main(void) {
    printf("%u\n", wrap(1500));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bad.c ids.c -o bad
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccufPHLr.o: in function `main':
bad.c:(.text+0xe): undefined reference to `wrap'
collect2: error: ld returned 1 exit status
```

The compiler believed your prototype, so `bad.c` compiled. The linker then searched the
shared namespace for `wrap` and did not find it, because `ids.c` kept its `wrap` internal.
From outside the unit, a `static` function might as well not exist. If you need it
elsewhere, it should not be `static`, and if it is `static` on purpose, call it only from
within its own file.
````
