---
id: the-standards
title: "C89 to C23"
summary: "C is a language with editions. See which edition your compiler is speaking, what each one added, and what the next one, C2y, is already doing in the compilers."
minutes: 16
objectives:
  - Name what each of C89, C99, C11, C17 and C23 added
  - Read __STDC_VERSION__ and choose a standard with -std
  - Say which C2y features GCC 15 and Clang 21 already accept
sources:
  - title: "N3220: the C23 working draft, Annex M (change history)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: C language, standard revisions"
    url: https://en.cppreference.com/w/c/language/history
  - title: "GCC: Options controlling C dialect"
    url: https://gcc.gnu.org/onlinedocs/gcc/C-Dialect-Options.html
resources:
  - title: "WG14: the C standards committee"
    url: https://www.open-std.org/jtc1/sc22/wg14/
    kind: reference
    note: The committee's page, with every paper (the N numbers) it has discussed.
  - title: "cppreference: C compiler support"
    url: https://en.cppreference.com/w/c/compiler_support
    kind: reference
    note: Which compiler supports which feature of C23 and C2y.
---

The course so far wrote "C23" and moved on. That name is one edition in a series, and the
edition decides what your compiler accepts, which headers declare what, and whether the
code you copy from a ten-year-old answer even builds. C has a standard in the way
JavaScript has ECMAScript: a committee, **WG14**, publishes a document, and compilers
implement it. This lesson is the map of the editions and how to ask a compiler which one
it is using.

## The editions

Each edition is an ISO document numbered 9899. The macro `__STDC_VERSION__` (more on it
below) carries the year and month of the edition, so the table lists it too.

```text
C89   ANSI X3.159-1989, adopted by ISO as C90 in 1990
      prototypes, void, const, volatile, enum, the standard library
C95   Amendment 1 to C90                         __STDC_VERSION__ 199409L
      wide characters, digraphs, <iso646.h>
C99   ISO/IEC 9899:1999                         __STDC_VERSION__ 199901L
      // comments, declarations anywhere, long long, <stdint.h>, <stdbool.h>,
      inline, restrict, variable length arrays, designated initializers
C11   ISO/IEC 9899:2011                         __STDC_VERSION__ 201112L
      _Generic, _Static_assert, _Alignas, <stdatomic.h>, <threads.h>,
      anonymous structs and unions
C17   ISO/IEC 9899:2018                         __STDC_VERSION__ 201710L
      defect fixes only, no new features
C23   ISO/IEC 9899:2024                         __STDC_VERSION__ 202311L
      bool, nullptr, constexpr, typeof, #embed, [[attributes]], <stdbit.h>
C2y   in progress; no edition number yet
```

Two things in that table trip people up. C17 is really published in 2018, but its macro
says `201710L` because the work finished in October 2017. And C23 was finished in
2023 but published by ISO in 2024, so the document number says 9899:2024 while the macro
says `202311L`. Always trust the macro, not the document year.

C99 also deleted two habits from C89: a function used without a declaration is no longer
silently assumed to return `int`, and a declaration without a type is no longer `int`.
Compilers still tolerated both for decades, which is why old code is full of them.

## Ask the compiler

Use the preprocessor alone to print the macro for each edition. `-E` stops after
preprocessing and `-P` drops the line markers:

```console
$ for s in c89 c99 c11 c17 c23 c2y; do printf "%s: " $s; echo __STDC_VERSION__ | gcc -std=$s -E -P -; done
c89: __STDC_VERSION__
c99: 199901L
c11: 201112L
c17: 201710L
c23: 202311L
c2y: 202500L
```

C89 prints the token back unchanged because `__STDC_VERSION__` did not exist then: the
macro arrived with Amendment 1. Code that must also build as C89 tests it with
`#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 199901L`, never with the bare
comparison.

The `-std=` flag has two spellings per edition. `-std=c23` asks for the strict standard.
`-std=gnu23` asks for the standard plus the compiler vendor's extensions, and it is what
you get when you pass nothing:

```console
$ gcc -dM -E -x c /dev/null | grep -E '__STDC_VERSION__|__STRICT_ANSI__'
#define __STDC_VERSION__ 202311L
$ clang -dM -E -x c /dev/null | grep -E '__STDC_VERSION__|__STRICT_ANSI__'
#define __STDC_VERSION__ 201710L
```

The two compilers do not share a default. GCC 15 defaults to `gnu23`, Clang 21 to `gnu17`.
That is the first reason the course writes `-std=c23` in every command. The second is the
macro `__STRICT_ANSI__`: it appears with `-std=c23` and disappears with `-std=gnu23`, and
the next lessons show it hiding library functions.

## The edition decides what compiles

A file written in the style of 1989, compiled by the compiler with the strict flags of
that edition, shows what C99 added. This program uses a `//` comment and declares its loop
variable in the `for`:

```c
// a C99 line comment
#include <stdio.h>

int main(void) {
    int n = 3;
    for (int i = 0; i < n; i++)
        printf("%d\n", i);
    return 0;
}
```

```console
$ gcc -std=c89 -pedantic-errors feat.c -o f
feat.c:1:1: error: C++ style comments are not allowed in ISO C90
    1 | // a C99 line comment
      | ^
feat.c:1:1: note: (this will be reported only once per input file)
feat.c: In function 'main':
feat.c:6:5: error: 'for' loop initial declarations are only allowed in C99 or C11 mode
    6 |     for (int i = 0; i < n; i++)
      |     ^~~
feat.c:6:5: note: use option '-std=c99', '-std=gnu99', '-std=c11' or '-std=gnu11' to compile your code
$ gcc -std=c99 -pedantic-errors feat.c -o f
$ ./f
0
1
2
```

Without `-pedantic-errors` GCC accepts both constructs even under `-std=c89`, because it
treats them as extensions. The flag turns every use of something outside the chosen
standard into an error, which is how you prove a file really is C89 or C99.

Now the other direction. This program uses three C23 features: the `bool` keyword
without `<stdbool.h>`, `nullptr`, and `constexpr`:

```c
#include <stdio.h>

int main(void) {
    bool ok = true;
    int *p = nullptr;
    constexpr int limit = 1000;
    printf("%d %d %d\n", ok, p == nullptr, limit);
    return 0;
}
```

```console
$ gcc -std=c23 modern.c -o modern && ./modern
1 1 1000
$ gcc -std=c17 modern.c -o modern
modern.c: In function 'main':
modern.c:4:5: error: unknown type name 'bool'
    4 |     bool ok = true;
      |     ^~~~
modern.c:2:1: note: 'bool' is defined in header '<stdbool.h>'; this is probably fixable by adding '#include <stdbool.h>'
    1 | #include <stdio.h>
  +++ |+#include <stdbool.h>
    2 | 
```

Clang says the same thing in its own words and, because it keeps going, reports all three
at once:

```console
$ clang -std=c17 modern.c -o modern
modern.c:4:5: error: use of undeclared identifier 'bool'
    4 |     bool ok = true;
      |     ^~~~
modern.c:5:14: error: use of undeclared identifier 'nullptr'
    5 |     int *p = nullptr;
      |              ^~~~~~~
modern.c:6:5: error: use of undeclared identifier 'constexpr'
    6 |     constexpr int limit = 1000;
      |     ^~~~~~~~~
```

The C23 list in N3220's Annex M is longer than any one lesson holds: `typeof`,
`auto` type inference, binary literals like `0b101`, the digit separator `1'000`, the
`[[nodiscard]]` family of attributes, `#embed` and `#elifdef`, `_BitInt`, `<stdbit.h>`
and `<stdckdint.h>`, an empty initializer `{}`, and a rule that signed integers are
two's complement. It also took four functions that POSIX had for decades,
`strdup`, `strndup`, `memccpy` and `gmtime_r`, into the language itself. The next lesson
shows why that last item matters.

## What C2y is bringing

After C23 the committee began the next edition and named it **C2y**: the `y` is a
placeholder, because nobody knows which year it will finish. There is no final text, so
`-std=c2y` is a moving target, and each compiler implements a different slice of what the
committee has accepted so far. Four small accepted features show it. `0o17` is an octal
literal with an explicit prefix, `_Countof(a)` gives the element count of an array,
`if (int x = f(); x > 2)` declares a variable in the condition, and `break outer;` leaves
a named loop.

```console
$ clang -std=c2y y.c -o y && ./y
15
4
$ gcc -std=c2y y.c -o y
y.c:6:21: error: implicit declaration of function '_Countof' [-Wimplicit-function-declaration]
$ gcc -std=c2y nl.c -o nl && ./nl
done
$ clang -std=c2y nl.c -o nl
nl.c:5:34: error: expected ';' after break statement
```

Clang 21 knows `0o17` and `_Countof` but not named loops. GCC 15 knows named loops and
`if` declarations (with `-std=c23 -pedantic` it warns "ISO C does not support if
declarations before C2Y") but not `_Countof`. Even the version number disagrees:
`202500L` from GCC, `202400L` from Clang. Do not ship code that depends on C2y. Treat it
as a preview, and read the committee's papers (the N numbers on the WG14 page) when you
want to know what a feature will finally look like.

```quiz
id: std-which-macro
question: "You compile with `gcc -std=c11` and print `__STDC_VERSION__`. What does it say?"
options:
  - text: "`201112L`"
    correct: true
    why: C11's number is the year and month it was finished, 2011 and 12.
  - text: "`201710L`"
    why: That is C17, a bug-fix edition after C11.
  - text: "`199901L`"
    why: That is C99, two editions earlier.
  - text: "Nothing: the macro is undefined before C23."
    why: The macro arrived with Amendment 1 in 1995. Only -std=c89 leaves it undefined.
explain: "`__STDC_VERSION__` is the year and month of the edition. C11 is `201112L`, and only plain C89 and C90 leave the macro undefined."
```

```quiz
id: std-which-edition
question: "A file uses `nullptr` and `constexpr` and declares `bool ok` with no include. It builds under `-std=c23` and fails under `-std=c17`. Which edition made those spellings keywords?"
options:
  - text: C23.
    correct: true
    why: "Annex M lists bool, true, false, static_assert and thread_local becoming keywords, plus nullptr and constexpr."
  - text: C99.
    why: "C99 added _Bool and the header <stdbool.h>, not the keyword bool."
  - text: C11.
    why: "C11 added _Static_assert and _Generic with underscore spellings, not these."
  - text: C2y.
    why: "C2y is still a draft, and these were already accepted in C23."
explain: "C23 turned bool, true, false and static_assert into keywords and added nullptr and constexpr, which is why a C17 compiler does not know them."
```

```quiz
id: std-default
question: "You compile a file with no `-std` flag. Which statement is true on this sandbox?"
options:
  - text: "GCC 15 uses `gnu23` and Clang 21 uses `gnu17`, so the same file can mean different things."
    correct: true
    why: The -dM -E output above shows 202311L for GCC and 201710L for Clang.
  - text: "Both compilers use the newest standard, C23."
    why: Clang 21 prints 201710L by default.
  - text: "Both compilers use strict ISO C with no extensions."
    why: The default is a gnu dialect, which includes the vendor's extensions.
  - text: "Both use C89 for compatibility."
    why: Neither has defaulted to C89 for many years.
explain: "The default dialect is a compiler decision. GCC 15 picks gnu23 and Clang 21 picks gnu17, which is why portable build scripts name the standard."
```

## Write C99 that C23 also accepts

Code that has to build with old compilers is written to the older edition and then proven
with the strict flags. The starter below is written in C23 style. Rewrite it so it
builds under `-std=c99 -pedantic-errors` and still builds as C23, printing the same line
in both.

````task
id: write-c99
title: Make a C23 program valid C99
goal: |
  In `~/lab/standards-and-portability/c99`, `main.c` uses `bool` without an
  include, `nullptr`, `constexpr`, a binary literal and a digit separator. Rewrite it
  so it compiles under `gcc -std=c99 -pedantic-errors -Wall -Wextra` and under C23,
  and prints exactly `ok=1 null=1 flags=5 limit=1000` in both.
hints:
  - "`<stdbool.h>` gives C99 `bool`, `true` and `false`. `NULL` replaces `nullptr`, and a `#define` or plain `const int` replaces `constexpr`."
  - "C99 has no binary literal. Write `5`, or `0x5`, and no `'` inside a number."
  - "Check it yourself with `gcc -std=c99 -pedantic-errors -Wall -Wextra main.c -o main && ./main`."
folder: /home/learner/lab/standards-and-portability/c99
setup: |
  mkdir -p /home/learner/lab/standards-and-portability/c99
  cd /home/learner/lab/standards-and-portability/c99
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  constexpr int limit = 1'000;

  int main(void) {
      bool ok = true;
      int *p = nullptr;
      int flags = 0b101;
      printf("ok=%d null=%d flags=%d limit=%d\n", ok, p == nullptr, flags, limit);
      return 0;
  }
  C
checks:
  - name: it builds and runs as strict C99
    run: |
      cd /home/learner/lab/standards-and-portability/c99 && t=$(mktemp -d) && gcc -std=c99 -pedantic-errors -Wall -Wextra main.c -o "$t/p" 2>&1 && "$t/p"
    expect: ok=1 null=1 flags=5 limit=1000
  - name: it has no C23-only spellings left and still runs as C23
    run: |
      cd /home/learner/lab/standards-and-portability/c99 && if grep -qE "nullptr|constexpr|0b[01]" main.c; then echo C23-only spellings remain; else cy-run .; fi
    expect: ok=1 null=1 flags=5 limit=1000
solution: |
  cd /home/learner/lab/standards-and-portability/c99
  cat > main.c <<'C'
  #include <stdbool.h>
  #include <stdio.h>

  #define LIMIT 1000

  int main(void) {
      bool ok = true;
      int *p = NULL;
      int flags = 0x5;
      printf("ok=%d null=%d flags=%d limit=%d\n", ok, p == NULL, flags, LIMIT);
      return 0;
  }
  C
  gcc -std=c99 -pedantic-errors -Wall -Wextra main.c -o main
  ./main
````

````mistakes
Asking for a newer feature from an older edition. The compiler does not say "this needs
C23"; it says the name is unknown, because to a C17 compiler `nullptr` is just an
identifier nobody declared:

```console
$ clang -std=c17 modern.c -o modern
modern.c:5:14: error: use of undeclared identifier 'nullptr'
    5 |     int *p = nullptr;
      |              ^~~~~~~
```

When a name the standard clearly defines is "undeclared", check `-std` and the compiler
version first, before you hunt for a missing include.

Reading the year in a document number as the macro. C23 is `ISO/IEC 9899:2024` but
`__STDC_VERSION__` is `202311L`. A test like `#if __STDC_VERSION__ >= 202400L` is false
on a compiler that implements all of C23.
````
