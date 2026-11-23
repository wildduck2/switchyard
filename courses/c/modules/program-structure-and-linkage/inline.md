---
id: inline
title: inline semantics
summary: "inline lets a function body live in a header so the compiler can paste it into callers. C's rule is exact: an inline definition still needs one external definition somewhere, or static inline, or the program may not link."
minutes: 16
objectives:
  - Use inline to put a small function body in a header for speed
  - State C's rule that one external definition must exist for an inline function
  - Choose between an external inline definition and static inline, and read the link error when neither is present
sources:
  - title: "cppreference: inline function specifier"
    url: https://en.cppreference.com/w/c/language/inline
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "N3220: the C23 working draft"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "GCC: An Inline Function is As Fast As a Macro"
    url: https://gcc.gnu.org/onlinedocs/gcc/Inline.html
    kind: reference
    note: GCC's account of its inline handling, including where it differs from the standard's default.
---

The last lesson ended on a rule, that a function body in a header, included by two
units, is a `multiple definition` error. Yet sometimes you want the body visible in a
header, so that a small, frequently called function can be pasted straight into each
caller instead of paying for a call. C's answer is the `inline` specifier. It is useful
and subtle, because `inline` in C does not mean what it means in C++ and does not simply
switch off the one-definition rule. It turns the rule into a precise bargain, and getting
the bargain wrong produces a link error that confuses nearly everyone the first time.

## inline puts a body in a header

Mark a function `inline` and define it in a header. A colour packer, called all over a
renderer, is a fair candidate, here in `rgb.h`:

```c
#ifndef RGB_H
#define RGB_H

#include <stdint.h>

/* An inline definition: fast, header-visible, but needs ONE external definition somewhere. */
inline uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b) {
    return ((uint32_t)r << 16) | ((uint32_t)g << 8) | b;
}

#endif
```

A caller, `main.c`, includes the header and uses it like any function:

```c
#include <stdio.h>
#include "rgb.h"

int main(void) {
    printf("%06x\n", pack_rgb(0x12, 0x34, 0x56));
    return 0;
}
```

The promise of `inline` is that the compiler may replace the call with the body, saving
the call. The word is a request, not a command, and the compiler decides. That freedom is
the root of the rule, because whether a real function still has to exist depends on a
decision the compiler makes for each call.

## The bargain, and the error when you miss it

This is C's rule. An `inline` function definition with neither `static` nor `extern` is
an *inline definition*. It is not an external definition, and it is used only when the
compiler chooses to inline the call. If the compiler does not inline a call, say because
optimisation is off, it emits an ordinary call to an external `pack_rgb`, and that
external definition has to exist in exactly one unit. Build the two files above with
optimisation off, and nothing provides it:

```console
$ gcc -std=c23 -Wall -Wextra -O0 main.c -o rgb
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/cclyqr22.o: in function `main':
main.c:(.text+0x18): undefined reference to `pack_rgb'
collect2: error: ld returned 1 exit status
```

At `-O0` the compiler did not inline the call. It emitted a call to an external
`pack_rgb`, and there was none, so the linker failed. Turn optimisation on, and the same
source links, because now the compiler inlines the call and needs no external function at
all:

```console
$ gcc -std=c23 -Wall -Wextra -O2 main.c -o rgb
$ ./rgb
123456
```

A function that links at `-O2` and fails at `-O0` is the signature of a missing inline
definition. You do not want a program whose linkability depends on the optimiser, so you
supply the one external definition yourself.

## Supplying the one external definition

The standard way is to write, in exactly one `.c`, a declaration of the function with
`extern`. That turns the header's inline definition into the single external definition
the program can call when it is not inlined. Here that file is `rgb.c`:

```c
#include "rgb.h"
extern uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b);  /* emit the one external definition */
```

Now it links at any optimisation level:

```console
$ gcc -std=c23 -Wall -Wextra -O0 main.c rgb.c -o rgb
$ ./rgb
123456
```

`nm` shows exactly one unit carrying the symbol. `main.o` leaves it undefined, and `rgb.o`
provides it:

```console
$ gcc -std=c23 -O0 -c main.c rgb.c
$ nm main.o | grep pack_rgb
                 U pack_rgb
$ nm rgb.o | grep pack_rgb
0000000000000000 T pack_rgb
```

There is one `T`, and a `U` in every unit with a call that was not inlined. That is the
same shape as every other shared function. `inline` only let the body also sit in the
header for the compiler to use when it can.

## static inline: the simpler alternative

Most header-only helpers do not want a shared external function at all. Write
`static inline`, and each unit gets its own private copy with internal linkage, so there
is nothing to share and nothing to forget. In one file, `sm.c`, that looks like this:

```c
#include <stdint.h>
#include <stdio.h>

static inline uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b) {
    return ((uint32_t)r << 16) | ((uint32_t)g << 8) | b;
}

int main(void) {
    printf("%06x\n", pack_rgb(0x12, 0x34, 0x56));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -O0 sm.c -o sm
$ ./sm
123456
```

No external definition is needed at any optimisation level, because every unit is
self-sufficient. The cost is that each unit has its own copy if the call is not inlined, a
few bytes, and the function has a different address in each unit. For a small header
helper that trade is almost always right, which is why `static inline` is the common form
you will see. Plain `inline` with one external definition is for when you deliberately
want a single shared copy that is not inlined.

```quiz
id: inline-o0-o2
question: "A header has `inline int sq(int x) { return x*x; }` with no other definition. `gcc main.c -o p` fails to link, but `gcc -O2 main.c -o p` succeeds. Why?"
options:
  - text: "At `-O2` the compiler inlines the call and needs no external `sq`, but at `-O0` it emits a call to an external `sq` that nobody defined."
    correct: true
    why: A plain inline definition is not external, so without inlining, the call needs an external definition that is missing.
  - text: "`-O2` turns off the one-definition rule."
    why: Optimisation does not change linkage rules. It changes whether the call is inlined, which decides whether the external symbol is needed.
  - text: "`-O0` is not valid C23, so the compiler rejects it."
    why: "`-O0` is a normal optimisation level. The difference is inlining, not language validity."
  - text: "The function is too small to compile without optimisation."
    why: Size is irrelevant. The issue is the missing external definition when the call is not inlined.
explain: "A plain `inline` definition can be used only when the compiler inlines the call. Otherwise an external definition must exist. `-O2` inlines and avoids the need, and `-O0` exposes it."
```

```quiz
id: static-inline-choice
question: You want a tiny helper defined in a header, with no external symbol to manage, that links at any optimisation level. Which form do you use?
options:
  - text: "`static inline`, so each unit gets its own private copy and nothing needs to be shared."
    correct: true
    why: "`static inline` gives each unit internal linkage, so no single external definition is required."
  - text: "Plain `inline` with no other definition, and hope the compiler always inlines it."
    why: Relying on the optimiser to inline is exactly the fragile case that fails at `-O0`.
  - text: "A plain function definition in the header."
    why: That is a non-inline definition in a header, which collides across units with `multiple definition`.
  - text: "`extern inline` in the header."
    why: "`extern inline` in the header emits an external definition in every including unit, so two units would collide."
explain: "For a self-contained header helper, `static inline` is the safe default. Every unit is independent, so there is no external definition to provide exactly once."
```

## Make an inline function link

```task
id: inline-link
title: Give an inline function its external definition
goal: |
  In `~/lab/program-structure-and-linkage/color`, `color.h` defines an `inline` function
  `pack_rgb`, and `main.c` calls it, but the project does not link. Built without
  optimisation, the call is not inlined and needs an external `pack_rgb` that nothing
  provides.

  Fix it by supplying the one external definition. Create `color.c` that includes
  `"color.h"` and declares `extern uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b);`,
  which emits the single external definition. Do not change `color.h` or `main.c`.

  The program prints exactly:

  ```
  123456
  ```

  Build with `gcc main.c color.c -o color`. One check runs it with `cy-run`, and the other
  links your definition against a hidden test with `cy-test`.
hints:
  - "The fix is one short file. `color.c` includes the header, then has a single line, `extern uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b);`"
  - "That `extern` redeclaration turns the header's inline definition into the program's one external definition."
  - "An alternative the lesson covers is making the header's function `static inline`, but this task asks for the external definition."
folder: /home/learner/lab/program-structure-and-linkage/color
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/color
  cd /home/learner/lab/program-structure-and-linkage/color
  [ -f color.h ] || cat > color.h <<'C'
  #ifndef COLOR_H
  #define COLOR_H

  #include <stdint.h>

  inline uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b) {
      return ((uint32_t)r << 16) | ((uint32_t)g << 8) | b;
  }

  #endif
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "color.h"

  int main(void) {
      printf("%06x\n", pack_rgb(0x12, 0x34, 0x56));
      return 0;
  }
  C
checks:
  - name: the program links and prints the packed colour
    run: cy-run /home/learner/lab/program-structure-and-linkage/color
    expect: "123456"
  - name: pack_rgb is callable as an external function
    run: |
      cy-test /home/learner/lab/program-structure-and-linkage/color <<'C'
      #include <cy/assert.h>
      #include "color.h"

      CY_TEST(packs) {
          CY_ASSERT_EQ(pack_rgb(0x12, 0x34, 0x56), 0x123456);
          CY_ASSERT_EQ(pack_rgb(0xff, 0x00, 0x00), 0xff0000);
          CY_ASSERT_EQ(pack_rgb(0, 0, 0xab), 0xab);
      }
      C
    expect: ok
solution: |
  cd /home/learner/lab/program-structure-and-linkage/color
  cat > color.c <<'C'
  #include "color.h"
  extern uint32_t pack_rgb(uint8_t r, uint8_t g, uint8_t b);
  C
  gcc main.c color.c -o color
  ./color
```

````mistakes
The confusing part is that the same source links or fails depending on optimisation, which
makes the bug look like a toolchain problem. It is not:

```console
$ gcc -std=c23 -Wall -Wextra -O0 main.c -o rgb
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/cclyqr22.o: in function `main':
main.c:(.text+0x18): undefined reference to `pack_rgb'
collect2: error: ld returned 1 exit status
```

An `undefined reference` to a function you can plainly see defined in the header means the
definition is an inline definition, which is not an external one. The compiler chose not
to inline a call, here because of `-O0`, so it needs the external `pack_rgb`, and you never
provided it. The fix is never to raise the optimisation level and hope. Add the one
external definition, with `extern` in a single `.c`, or make the function `static inline`
so that none is needed.
````
