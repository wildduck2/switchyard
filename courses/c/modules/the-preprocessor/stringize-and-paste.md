---
id: stringize-and-paste
title: Stringize and token paste
summary: Turn a macro argument into a string literal with #, join two tokens into one with ##, and learn the one-pass rule that decides whether a macro argument expands first.
minutes: 16
objectives:
  - Use # to stringize a macro argument and ## to paste two tokens into one identifier
  - Explain why # and ## see the raw argument, and use a second macro layer to expand it first
  - Read the preprocessor error when ## forms something that is not a token
sources:
  - title: "cppreference: # and ## operators"
    url: https://en.cppreference.com/w/c/preprocessor/replace
  - title: "N3220 (C23 working draft): 6.10.4.2 The # operator"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "GCC: Stringizing and Concatenation"
    url: https://gcc.gnu.org/onlinedocs/cpp/Stringizing.html
resources:
  - title: "cppreference: Translation phases"
    url: https://en.cppreference.com/w/c/language/translation_phases
    kind: reference
    note: Where macro expansion sits, which is why # and ## act before an argument is expanded.
---

A macro's body is mostly text that gets pasted through unchanged. Two operators are the
exception: inside a function-like macro, `#` and `##` transform a parameter instead of
just copying it. `#` turns an argument into a string literal; `##` welds two tokens into
one. They are how a macro can mention its argument's source text (for a log message or an
assertion) and how one macro name can generate several identifiers. Both operate on the
argument *before* it is macro-expanded, and that timing is the one rule you have to hold
in your head.

## `#`: an argument as a string

The **stringize operator** `#`, placed before a parameter in a function-like macro's
body, replaces that parameter with a string literal holding the argument's source text.
It is what lets a check report the condition it tested, in the words you wrote:

```c
#include <stdio.h>

#define CHECK(expr) \
    do { if (!(expr)) printf("check failed: %s\n", #expr); } while (0)

int main(void) {
    int status = 404;
    CHECK(status == 200);
    return 0;
}
```

The body spans two lines, so each non-final line ends with a backslash: a macro
definition is one logical line, and `\` at the end of a line joins it to the next. The
`do { ... } while (0)` wrapper is the standard way to make a multi-statement macro behave
like one statement; a later note returns to it. Look at what `#expr` became:

```console
$ gcc -E stringize.c | tail -n 6
# 6 "stringize.c"
int main(void) {
    int status = 404;
    do { if (!(status == 200)) printf("check failed: %s\n", "status == 200"); } while (0);
    return 0;
}
```

`#expr` turned the argument `status == 200` into the string literal `"status == 200"`.
The run prints the condition back to you:

```console
$ gcc -std=c23 -Wall -Wextra stringize.c -o prog
$ ./prog
check failed: status == 200
```

The preprocessor stringizes the text exactly as written, collapsing runs of whitespace to
one space and escaping any `"` or `\` so the result is a valid literal. The compiler never
computes `status == 200` to decide the string; the string is built from the characters you
typed.

## The one-pass rule: `#` sees the raw argument

Here is the subtlety that trips everyone once. `#` stringizes the argument *as written*,
not what the argument would expand to. If you stringize a macro name, you get the name,
not its value. To get the value, you pass the argument through one more macro first, so it
expands before the `#` sees it:

```c
#include <stdio.h>

#define STR(x)  #x
#define XSTR(x) STR(x)

#define PROTO_VERSION 23

int main(void) {
    printf("STR  = %s\n", STR(PROTO_VERSION));
    printf("XSTR = %s\n", XSTR(PROTO_VERSION));
    return 0;
}
```

```console
$ gcc -E twolayer.c | tail -n 5
int main(void) {
    printf("STR  = %s\n", "PROTO_VERSION");
    printf("XSTR = %s\n", "23");
    return 0;
}
$ ./prog
STR  = PROTO_VERSION
XSTR = 23
```

`STR(PROTO_VERSION)` stringized the literal token `PROTO_VERSION`, because `#` acts on the
argument before expansion. `XSTR(PROTO_VERSION)` is `STR(x)` with `x` being
`PROTO_VERSION`: arguments *are* expanded before being substituted into a body that has no
`#` or `##` next to them, so `x` becomes `23`, and the inner `STR` then stringizes `23`.
The two-macro pair `STR` and `XSTR` is the standard idiom for stringizing a macro's value,
and you reach for it whenever you want a constant's number in a string.

```quiz
id: stringize-raw
question: "`#define WIDTH 64` and `#define S(x) #x`. What string is `S(WIDTH)`?"
options:
  - text: '`"WIDTH"`, because `#` stringizes the argument text before it is expanded.'
    correct: true
    why: "The stringize operator acts on the raw token `WIDTH`, so expansion to 64 never happens here."
  - text: '`"64"`, because `WIDTH` expands first.'
    why: "An argument next to `#` is not expanded; you need a second macro layer to get `\"64\"`."
  - text: '`WIDTH` with no quotes, as an identifier.'
    why: "`#` always produces a string literal, so the result is quoted."
  - text: "It is a compile error."
    why: "It is valid; it simply stringizes the name rather than the value."
explain: "`#` sees the argument before macro expansion, so `S(WIDTH)` is `\"WIDTH\"`. Routing through `#define XS(x) S(x)` would expand `WIDTH` to 64 first, giving `\"64\"`."
```

## `##`: pasting two tokens into one

The **token-paste operator** `##` joins the tokens on its left and right into a single
token. Its common use is building an identifier from a fixed prefix and a varying name, so
one macro call reaches a family of functions or variables:

```c
#include <stdio.h>

void do_open(void)  { printf("opening\n"); }
void do_close(void) { printf("closing\n"); }

#define DISPATCH(action) do_##action()

int main(void) {
    DISPATCH(open);
    DISPATCH(close);
    return 0;
}
```

```console
$ gcc -E paste.c | tail -n 5
int main(void) {
    do_open();
    do_close();
    return 0;
}
$ ./prog
opening
closing
```

`do_##action` pasted `do_` to `open` to form the single identifier `do_open`, which then
calls that function. Without `##`, `do_ action` would be two separate tokens and a syntax
error. The pasted result must be a legal token, and it is the preprocessor, not the
compiler, that insists on it.

`##` has the same one-pass behaviour as `#`: an operand of `##` is not expanded first. So
`DISPATCH(WIDTH)` would try to paste the literal token `WIDTH`, not its value. When you
need to paste a macro's value, wrap it in a helper layer exactly as with stringize, and
let the argument expand before the `##` runs:

```c
#define GLUE(a, b)  a ## b
#define XGLUE(a, b) GLUE(a, b)
#define WIDTH 32

int GLUE(w_, WIDTH);
int XGLUE(w_, WIDTH);
```

```console
$ gcc -E pasteexp.c | tail -n 2
int w_WIDTH;
int w_32;
```

`GLUE(w_, WIDTH)` pasted the unexpanded token, giving `w_WIDTH`; `XGLUE` expanded `WIDTH`
to `32` first, giving `w_32`. Same rule, same fix: one extra layer when you want the value.

```quiz
id: paste-trace
question: "`#define JOIN(p, n) p##n` and `#define EVT 2`. What identifier does `JOIN(irq_, EVT)` produce?"
options:
  - text: "`irq_EVT`, because `##` pastes the raw operand without expanding `EVT`."
    correct: true
    why: "An operand of `##` is not macro-expanded, so the token `EVT` is pasted literally."
  - text: "`irq_2`, because `EVT` expands to 2 before pasting."
    why: "`##` suppresses expansion of its operands; a second macro layer would be needed to get `irq_2`."
  - text: "`irq_ EVT`, two separate tokens."
    why: "`##` joins them into one token; there is no space in the result."
  - text: "It is undefined behaviour."
    why: "It is well defined: the paste forms the valid identifier `irq_EVT`."
explain: "`##` does not expand its operands, so `JOIN(irq_, EVT)` is `irq_EVT`. Wrapping with `#define XJOIN(p, n) JOIN(p, n)` would expand `EVT` to 2 first and yield `irq_2`."
```

## Build a version string with both layers

```task
id: version-string
title: Turn two numeric macros into one string
goal: |
  A build stamps its protocol version into log lines as text. In
  `~/lab/the-preprocessor/version`, finish `ver.h` so `VERSTR` is the string `"2.7"`,
  built from the object-like macros `MAJOR` (2) and `MINOR` (7), never hard-coded. The
  starter stringizes the macro names directly, so it produces `"MAJOR.MINOR"`. Add the
  second macro layer so each number expands before it is stringized.
hints:
  - "Keep `STR(x)` as `#x`, and add `XSTR(x)` as `STR(x)` so its argument expands first."
  - "Adjacent string literals join: `XSTR(MAJOR) \".\" XSTR(MINOR)` becomes `\"2\" \".\" \"7\"` = `\"2.7\"`."
  - "`#` sees the raw argument, so `STR(MAJOR)` alone gives `\"MAJOR\"`; the extra layer is what expands it."
folder: /home/learner/lab/the-preprocessor/version
setup: |
  mkdir -p /home/learner/lab/the-preprocessor/version
  cd /home/learner/lab/the-preprocessor/version
  [ -f ver.h ] || cat > ver.h <<'H'
  #define STR(x) #x
  #define MAJOR 2
  #define MINOR 7
  #define VERSTR STR(MAJOR) "." STR(MINOR)
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "ver.h"
  int main(void) {
      printf("%s\n", VERSTR);
      return 0;
  }
  M
checks:
  - name: VERSTR expands the numbers before stringizing them
    run: |
      cy-test /home/learner/lab/the-preprocessor/version <<'T'
      #include <cy/assert.h>
      #include "ver.h"
      CY_TEST(verstr) {
          CY_ASSERT_STR(VERSTR, "2.7");
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-preprocessor/version
  cat > ver.h <<'H'
  #define STR(x)  #x
  #define XSTR(x) STR(x)
  #define MAJOR 2
  #define MINOR 7
  #define VERSTR XSTR(MAJOR) "." XSTR(MINOR)
  H
  cy-build .
```

````mistakes
`##` must leave behind something that is a single valid preprocessing token. Paste a digit
onto a `+` and there is no such token, so the preprocessor stops before the compiler ever
runs. GCC names both pieces:

```console
$ gcc -std=c23 -Wall -Wextra badpaste.c -o bp
badpaste.c: In function 'main':
badpaste.c:2:31: error: pasting "1" and "+" does not give a valid preprocessing token
    2 | int main(void) { int x = GLUE(1, +2); return x; }
      |                               ^
badpaste.c:1:20: note: in definition of macro 'GLUE'
```

Clang shows the junk token it would have formed:

```console
$ clang -std=c23 -Wall -Wextra badpaste.c -o bp
badpaste.c:2:26: error: pasting formed '1+', an invalid preprocessing token
    2 | int main(void) { int x = GLUE(1, +2); return x; }
      |                          ^
badpaste.c:1:22: note: expanded from macro 'GLUE'
    1 | #define GLUE(a, b) a ## b
```

When you see `does not give a valid preprocessing token`, you asked `##` to glue two
things that cannot be one token. The fix is almost always that you did not want to paste
there at all: you wanted the two tokens side by side (drop the `##`), or you wanted a value
pasted into a name and passed the wrong operand. `##` is only for building one identifier
or number out of pieces, never for stitching together an expression.
````
