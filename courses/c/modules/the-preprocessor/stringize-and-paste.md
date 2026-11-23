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
exception. Inside a function-like macro, `#` and `##` transform a parameter instead of
just copying it. `#` turns an argument into a string literal, and `##` joins two tokens
into one. They are how a macro can mention its argument's source text, for a log message
or an assertion, and how one macro name can generate several identifiers. Both work on the
argument before it is macro-expanded, and that timing is the one rule you have to keep in
your head.

## `#`: an argument as a string

The *stringize operator* `#`, placed before a parameter in a function-like macro's body,
replaces that parameter with a string literal holding the argument's source text. It is
how a check can report the condition it tested, in the words you wrote, as in
`stringize.c`:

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

The definition spans two lines, so the first one ends with a backslash. A macro
definition is one logical line, and `\` at the end of a line joins it to the next. The
`do { ... } while (0)` wrapper is the standard way to make a multi-statement macro behave
like one statement, and a later note returns to it. Look at what `#expr` became:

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

The preprocessor stringizes the text as written, collapsing runs of whitespace to one
space and escaping any `"` or `\` inside string and character literals so the result is a
valid literal. The compiler never computes `status == 200` to decide the string, which is
built from the characters you typed.

## The one-pass rule: `#` sees the raw argument

This is the subtlety that catches everyone once. `#` stringizes the argument as written,
not what the argument would expand to. If you stringize a macro name, you get the name, not
its value. To get the value, you pass the argument through one more macro first, so that
it expands before the `#` sees it, as `twolayer.c` does:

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
$ gcc -std=c23 -Wall -Wextra twolayer.c -o prog
$ ./prog
STR  = PROTO_VERSION
XSTR = 23
```

`STR(PROTO_VERSION)` stringized the literal token `PROTO_VERSION`, because `#` acts on the
argument before expansion. `XSTR(PROTO_VERSION)` is `STR(x)` with `x` being
`PROTO_VERSION`. Arguments are expanded before being substituted where no `#` or `##` is
next to them, so `x` becomes `23`, and the inner `STR` then stringizes `23`. The pair of
macros `STR` and `XSTR` is the standard idiom for stringizing a macro's value, and you use
it whenever you want a constant's number in a string.

```quiz
id: stringize-raw
question: "`#define WIDTH 64` and `#define S(x) #x`. What string is `S(WIDTH)`?"
options:
  - text: '`"WIDTH"`, because `#` stringizes the argument text before it is expanded.'
    correct: true
    why: "The stringize operator acts on the raw token `WIDTH`, so expansion to 64 never happens here."
  - text: '`"64"`, because `WIDTH` expands first.'
    why: "An argument next to `#` is not expanded, so you need a second macro layer to get `\"64\"`."
  - text: '`WIDTH` with no quotes, as an identifier.'
    why: "`#` always produces a string literal, so the result is quoted."
  - text: "It is a compile error."
    why: "It is valid, and it stringizes the name instead of the value."
explain: "`#` sees the argument before macro expansion, so `S(WIDTH)` is `\"WIDTH\"`. Routing through `#define XS(x) S(x)` would expand `WIDTH` to 64 first, giving `\"64\"`."
```

## `##`: pasting two tokens into one

The *token-paste operator* `##` joins the tokens on its left and right into a single
token. Its common use is building an identifier from a fixed prefix and a varying name, so
that one macro reaches a family of functions or variables, as in `paste.c`:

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
$ gcc -std=c23 -Wall -Wextra paste.c -o prog
$ ./prog
opening
closing
```

`do_##action` pasted `do_` to `open` to form the single identifier `do_open`, which then
calls that function. Written as `do_ action()` without `##`, the body would give two
separate tokens, `do_ open`, which is a syntax error. Written as `do_action()`, it would not
mention the parameter at all, because `do_action` is one identifier. The pasted result must
be a valid token, and it is the preprocessor, not the compiler, that insists on it.

`##` follows the same rule as `#`, and an operand of `##` is not expanded first. So
`DISPATCH(WIDTH)` would try to paste the literal token `WIDTH`, not its value. When you need
to paste a macro's value, wrap it in a helper layer exactly as with stringize, and let the
argument expand before the `##` runs, as in `pasteexp.c`:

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

`GLUE(w_, WIDTH)` pasted the unexpanded token, giving `w_WIDTH`, and `XGLUE` expanded
`WIDTH` to `32` first, giving `w_32`. The rule and the fix are the same, one extra layer
when you want the value.

```quiz
id: paste-trace
question: "`#define JOIN(p, n) p##n` and `#define EVT 2`. What identifier does `JOIN(irq_, EVT)` produce?"
options:
  - text: "`irq_EVT`, because `##` pastes the raw operand without expanding `EVT`."
    correct: true
    why: "An operand of `##` is not macro-expanded, so the token `EVT` is pasted literally."
  - text: "`irq_2`, because `EVT` expands to 2 before pasting."
    why: "`##` suppresses expansion of its operands, so a second macro layer would be needed to get `irq_2`."
  - text: "`irq_ EVT`, two separate tokens."
    why: "`##` joins them into one token, and there is no space in the result."
  - text: "It is undefined behaviour."
    why: "It is well defined, and the paste forms the valid identifier `irq_EVT`."
explain: "`##` does not expand its operands, so `JOIN(irq_, EVT)` is `irq_EVT`. Wrapping with `#define XJOIN(p, n) JOIN(p, n)` would expand `EVT` to 2 first and yield `irq_2`."
```

## Build a version string with both layers

```task
id: version-string
title: Turn two numeric macros into one string
goal: |
  A build stamps its protocol version into log lines as text. In
  `~/lab/the-preprocessor/version`, finish `ver.h` so `VERSTR` is the string `"2.7"`,
  built from the object-like macros `MAJOR`, which is 2, and `MINOR`, which is 7, never
  hard-coded. The
  starter stringizes the macro names directly, so it produces `"MAJOR.MINOR"`. Add the
  second macro layer so each number expands before it is stringized.
hints:
  - "Keep `STR(x)` as `#x`, and add `XSTR(x)` as `STR(x)` so its argument expands first."
  - "Adjacent string literals join, so `XSTR(MAJOR) \".\" XSTR(MINOR)` becomes `\"2\" \".\" \"7\"`, which is `\"2.7\"`."
  - "`#` sees the raw argument, so `STR(MAJOR)` alone gives `\"MAJOR\"`. The extra layer is what expands it."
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
`##` must leave behind a single valid preprocessing token. Paste a digit onto a `+` and
there is no such token, so the preprocessor stops before the compiler proper ever runs.
Here is `badpaste.c`:

```c
#define GLUE(a, b) a ## b
int main(void) { int x = GLUE(1, +2); return x; }
```

GCC names both pieces:

```console
$ gcc -std=c23 -Wall -Wextra badpaste.c -o bp
badpaste.c: In function 'main':
badpaste.c:2:31: error: pasting "1" and "+" does not give a valid preprocessing token
    2 | int main(void) { int x = GLUE(1, +2); return x; }
      |                               ^
badpaste.c:1:20: note: in definition of macro 'GLUE'
    1 | #define GLUE(a, b) a ## b
      |                    ^
```

Clang shows the junk token it would have formed:

```console
$ clang -std=c23 -Wall -Wextra badpaste.c -o bp
badpaste.c:2:26: error: pasting formed '1+', an invalid preprocessing token
    2 | int main(void) { int x = GLUE(1, +2); return x; }
      |                          ^
badpaste.c:1:22: note: expanded from macro 'GLUE'
    1 | #define GLUE(a, b) a ## b
      |                      ^
1 error generated.
```

When you see `does not give a valid preprocessing token`, you asked `##` to join two
things that cannot be one token. The fix is almost always that you did not want to paste
there at all. Either you wanted the two tokens side by side, so drop the `##`, or you wanted
a value pasted into a name and passed the wrong operand. `##` is only for building one
identifier or number out of pieces, never for joining up an expression.
````
