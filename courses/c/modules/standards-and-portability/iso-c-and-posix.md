---
id: iso-c-and-posix
title: "ISO C and POSIX"
summary: "The C standard describes a language and a small library. POSIX describes the operating system underneath. Feature-test macros are how a header decides which of the two you asked for."
minutes: 18
objectives:
  - Tell which of two functions is ISO C and which is POSIX
  - Use _POSIX_C_SOURCE to ask a header for the POSIX names, and place it correctly
  - Explain why -std=c23 hides functions that -std=gnu23 shows
sources:
  - title: "POSIX.1-2017: System Interfaces, feature test macros"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/functions/V2_chap02.html
  - title: "feature_test_macros(7)"
    url: https://man7.org/linux/man-pages/man7/feature_test_macros.7.html
  - title: "N3220: standard library headers (7.1.2)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "musl: functional differences from glibc"
    url: https://wiki.musl-libc.org/functional-differences-from-glibc.html
    kind: reference
    note: What musl does differently, including which macros gate which names.
---

A C programmer on Linux uses a mix of two things without noticing the seam. `printf`,
`malloc` and `strlen` are in the C standard. `fork`, `read`, `getline` and the
`<unistd.h>` header are not: they come from **POSIX**, the standard for the operating
system interface that Linux, macOS and the BSDs largely follow. Code that stays on the C
side runs on Windows and on a microcontroller. Code that reaches for POSIX runs on every
Unix. Knowing which side a function is on tells you where your program can go, and the
compiler will remind you with an error that looks unrelated to either.

## Two documents, one layer on top of the other

ISO C defines the language and a small library: strings, formatted output, memory,
math, time. It says nothing about files beyond streams, nothing about processes,
sockets, directories or threads before C11. POSIX (IEEE 1003.1, also published as the
Single UNIX Specification) takes C as its base and adds the system layer:

```text
ISO C (N3220)                      POSIX adds on top
printf, fopen, malloc, qsort       open, read, write, close, fork, exec, pipe
strlen, strcpy, memcpy             strtok_r, getline, strndup, ssize_t
time, strftime                     clock_gettime, nanosleep, <pthread.h>
<stdio.h> <stdlib.h> <string.h>    <unistd.h> <fcntl.h> <sys/stat.h> <sys/socket.h>
```

The boundary moves. N3220's change history (Annex M.2) says C23 harmonized with POSIX by
bringing in `strdup`, `strndup`, `memccpy`, `gmtime_r` and `localtime_r`: functions that
were POSIX-only for twenty years and are now ISO C. A function's side of the line
depends on the edition you ask for.

## A function that is missing until you ask

`strdup` copies a string into fresh heap memory. Compile the same four-line use under
three dialects:

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
    char *copy = strdup("switchyard");
    printf("%s\n", copy);
    free(copy);
    return 0;
}
```

```console
$ gcc -std=c11 dup.c -o dup
dup.c: In function 'main':
dup.c:6:18: error: implicit declaration of function 'strdup'; did you mean 'strcmp'? [-Wimplicit-function-declaration]
    6 |     char *copy = strdup("switchyard");
      |                  ^~~~~~
      |                  strcmp
dup.c:6:18: error: initialization of 'char *' from 'int' makes pointer from integer without a cast [-Wint-conversion]
$ gcc -std=gnu11 dup.c -o dup && ./dup
switchyard
$ gcc -std=c23 dup.c -o dup && ./dup
switchyard
$ gcc -std=c11 -D_POSIX_C_SOURCE=200809L dup.c -o dup && ./dup
switchyard
```

Under strict C11, `strdup` is not in the language, so the header does not declare it.
The compiler then sees an undeclared function, assumes it returns `int` the way C89
did, and complains that the `int` cannot be turned into a pointer. The message blames
your assignment; the cause is a missing declaration. Under C23 the function is ISO C and
the same file builds. Under `gnu11` the header offers POSIX names by default. And
`-D_POSIX_C_SOURCE=200809L` asks for POSIX.1-2008 explicitly, which is the whole fix.

Clang reads the same header and says the same thing in its own words:

```console
$ clang -std=c11 dup.c -o dup
dup.c:6:18: error: call to undeclared function 'strdup'; ISO C99 and later do not support implicit function declarations [-Wimplicit-function-declaration]
    6 |     char *copy = strdup("switchyard");
      |                  ^
```

## Feature-test macros

A **feature-test macro** is a macro you define before including a system header, to say
which standard's names you want. The header is written with `#if`s on those macros, so
the declaration of `strdup` is present or absent depending on what you defined. The ones
worth knowing, from feature_test_macros(7):

- `_POSIX_C_SOURCE`: a number, the POSIX edition. `200809L` is POSIX.1-2008, which has
  `getline`, `strdup`, `ssize_t` and most of what everyday programs use.
- `_XOPEN_SOURCE`: the X/Open (XSI) extensions on top of POSIX. A value of `700` means
  the 2008 edition.
- `_DEFAULT_SOURCE`: glibc's default set, POSIX plus a few BSD conveniences.
- `_GNU_SOURCE`: everything glibc has, including functions that exist nowhere else.

In `gnu` mode the library defines a sensible set for you, so you rarely need to write
them. They matter in strict mode, where nothing is defined. Here is what a program sees
under each setting:

```c
#include <stdio.h>
#include <unistd.h>

int main(void) {
#ifdef __STRICT_ANSI__
    puts("__STRICT_ANSI__ defined");
#else
    puts("__STRICT_ANSI__ not defined");
#endif
#ifdef _POSIX_C_SOURCE
    printf("_POSIX_C_SOURCE = %ldL\n", (long)_POSIX_C_SOURCE);
#else
    puts("_POSIX_C_SOURCE not defined");
#endif
#ifdef _GNU_SOURCE
    puts("_GNU_SOURCE defined");
#endif
    printf("_POSIX_VERSION = %ldL\n", (long)_POSIX_VERSION);
    return 0;
}
```

```console
$ gcc -std=c23 macros.c -o m && ./m
__STRICT_ANSI__ defined
_POSIX_C_SOURCE not defined
_POSIX_VERSION = 199009L
$ gcc -std=gnu23 macros.c -o m && ./m
__STRICT_ANSI__ not defined
_POSIX_C_SOURCE = 202405L
_POSIX_VERSION = 200809L
$ gcc -std=c23 -D_POSIX_C_SOURCE=200809L macros.c -o m && ./m
__STRICT_ANSI__ defined
_POSIX_C_SOURCE = 200809L
_POSIX_VERSION = 200809L
$ gcc -std=c23 -D_GNU_SOURCE macros.c -o m && ./m
__STRICT_ANSI__ defined
_POSIX_C_SOURCE = 202405L
_GNU_SOURCE defined
_POSIX_VERSION = 200809L
```

Read the first two blocks side by side. `-std=c23` sets `__STRICT_ANSI__`, and glibc
responds by offering ISO C and nothing else: `_POSIX_C_SOURCE` stays undefined and
`_POSIX_VERSION` reports the oldest POSIX, 1990. `-std=gnu23` leaves it unset and
glibc defines `_POSIX_C_SOURCE` itself, so `getline` is there. Strict mode plus a macro
you chose gives you exactly that edition of POSIX and no more.

The same effect hides `getline`. In strict C23 it is not declared, and neither is the
type `ssize_t`:

```console
$ gcc -std=c23 gl.c -o gl
gl.c: In function 'main':
gl.c:7:5: error: unknown type name 'ssize_t'; did you mean 'size_t'?
    7 |     ssize_t n = getline(&line, &cap, stdin);
      |     ^~~~~~~
      |     size_t
gl.c:7:17: error: implicit declaration of function 'getline' [-Wimplicit-function-declaration]
    7 |     ssize_t n = getline(&line, &cap, stdin);
      |                 ^~~~~~~
$ gcc -std=c23 -D_POSIX_C_SOURCE=200809L gl.c -o gl && echo hello | ./gl
6 hello
```

## Ask for the least you need

`_GNU_SOURCE` makes any of these errors go away, and that is the problem with it. It
turns on everything, including functions that only glibc has. `memmem`, which searches
memory for a byte string, is one: it is a GNU extension, so asking for POSIX 2008 does not
bring it in.

```console
$ gcc -std=c23 -D_POSIX_C_SOURCE=200809L mm.c -o mm
mm.c: In function 'main':
mm.c:6:23: error: implicit declaration of function 'memmem'; did you mean 'memset'? [-Wimplicit-function-declaration]
    6 |     const char *hit = memmem(hay, strlen(hay), "yard", 4);
      |                       ^~~~~~~
$ gcc -std=c23 -D_GNU_SOURCE mm.c -o mm && ./mm
yard
```

A file that compiles only with `_GNU_SOURCE` has quietly become glibc-only. The portable
habit is the reverse: define `_POSIX_C_SOURCE 200809L` for the POSIX you need, and reach
for `_GNU_SOURCE` only when you want a GNU function on purpose, with the intent
visible in the code.

## musl follows the same rules

musl, the small C library the Alpine distribution uses, honors the same macros, and the
two libraries draw the line in slightly different places. `musl-gcc` builds against
musl. `getline` needs the macro there too, but `strdup` under `-std=c23` is a difference:
glibc 2.43 declares it because C23 does, while musl does not.

```console
$ musl-gcc -std=c23 -static dup.c -o dup-musl
dup.c: In function 'main':
dup.c:6:18: error: implicit declaration of function 'strdup' [-Wimplicit-function-declaration]
    6 |     char *copy = strdup("switchyard");
      |                  ^~~~~~
$ musl-gcc -std=c23 -static -D_POSIX_C_SOURCE=200809L gl.c -o gl-musl && echo hello | ./gl-musl
6 hello
```

The fix for both libraries is the same line, which is the point: asking for POSIX with
the feature-test macro is portable across C libraries where relying on a compiler's
default dialect is not.

```quiz
id: posix-which-side
question: "Which of these is part of the ISO C standard (not just POSIX) as of C23?"
options:
  - text: "`strdup`, brought in by C23 from POSIX."
    correct: true
    why: "Annex M.2 lists strdup, strndup, memccpy, gmtime_r and localtime_r as harmonized with POSIX."
  - text: "`fork`, which creates a process."
    why: "ISO C has no processes. fork is POSIX only."
  - text: "`getline`, which reads a whole line into a growing buffer."
    why: "getline is POSIX.1-2008 and not in the C standard."
  - text: "`read`, from `<unistd.h>`."
    why: "unistd.h and read are POSIX. ISO C reads through streams such as fread."
explain: "C23 brought five POSIX functions into the language, strdup among them. fork, getline and read remain POSIX."
```

```quiz
id: posix-which-macro
question: "A file builds with `-std=gnu11` but `getline` is undeclared under `-std=c11`. What is the smallest portable fix?"
options:
  - text: "Define `_POSIX_C_SOURCE` as `200809L` before the first include."
    correct: true
    why: "POSIX.1-2008 has getline, and defining the macro first lets the header declare it."
  - text: "Define `_GNU_SOURCE` before the first include."
    why: "It works, but it also turns on every GNU extension and ties the file to glibc."
  - text: "Add `-std=gnu11` to the build and say nothing."
    why: "That hides the dependency on POSIX in the build flags instead of stating it in the code."
  - text: "Declare `getline` yourself with a prototype."
    why: "Writing the prototype by hand can disagree with the library and is not portable across versions."
explain: "Ask for exactly the POSIX edition you need, with `_POSIX_C_SOURCE 200809L` ahead of every include."
```

```quiz
id: posix-trace-strict
question: "With glibc you compile `-std=c23` and pass no `-D` flags. After including `<unistd.h>`, what does `#ifdef _POSIX_C_SOURCE` find?"
options:
  - text: "Nothing: it is undefined, because `-std=c23` is strict and glibc defines it only when POSIX names are enabled."
    correct: true
    why: "The captured output above shows _POSIX_C_SOURCE not defined under -std=c23, and defined as 202405L under gnu23."
  - text: "`202405L`, because glibc always defines it."
    why: "That is the value under gnu23, not the strict dialect."
  - text: "`200809L`, because it is the minimum edition."
    why: "Nothing is defined for you in strict mode, so there is no minimum value."
  - text: "A compile error."
    why: "An undefined macro in #ifdef is simply false, not an error."
explain: "Under -std=c23 the compiler defines `__STRICT_ANSI__` and glibc stays on ISO C names, so `_POSIX_C_SOURCE` is not defined unless you define it."
```

## Ask for POSIX the right way

The program below reads a line and copies it. It is compiled strictly, as C11 with pedantic
errors, the way a portable library might be checked. Make it build without turning to
`_GNU_SOURCE`.

````task
id: posix-guard
title: Guard the POSIX functions
goal: |
  In `~/lab/standards-and-portability/posix`, `main.c` uses `getline`, `ssize_t` and
  `strdup`, and the `cflags` file builds it as `-std=c11 -pedantic-errors`. Make it build
  clean and print `11 switchyard` for the input `switchyard`. Ask for POSIX.1-2008 with
  a feature-test macro in `main.c`, and do not use `_GNU_SOURCE`.
hints:
  - "The macro goes in `main.c`, on the first line, before any `#include`."
  - "`#define _POSIX_C_SOURCE 200809L`"
  - "Try `printf 'switchyard\\n' | cy-run .` from the folder."
folder: /home/learner/lab/standards-and-portability/posix
setup: |
  mkdir -p /home/learner/lab/standards-and-portability/posix
  cd /home/learner/lab/standards-and-portability/posix
  [ -f cflags ] || printf -- '-std=c11 -pedantic-errors\n' > cflags
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>

  int main(void) {
      char *line = NULL;
      size_t cap = 0;
      ssize_t n = getline(&line, &cap, stdin);
      if (n < 0)
          return 1;
      line[strcspn(line, "\n")] = '\0';
      char *copy = strdup(line);
      printf("%zd %s\n", n, copy);
      free(copy);
      free(line);
      return 0;
  }
  C
checks:
  - name: it builds clean under strict C11
    run: cy-build /home/learner/lab/standards-and-portability/posix
    expect: ok
  - name: it reads a line and copies it
    run: printf 'switchyard\n' | cy-run /home/learner/lab/standards-and-portability/posix
    expect: 11 switchyard
  - name: it asks for POSIX, not for GNU
    run: cd /home/learner/lab/standards-and-portability/posix && grep -q '_POSIX_C_SOURCE' main.c && ! grep -q '_GNU_SOURCE' main.c && echo yes || echo no
    expect: "yes"
solution: |
  cd /home/learner/lab/standards-and-portability/posix
  cat > main.c <<'C'
  #define _POSIX_C_SOURCE 200809L
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>

  int main(void) {
      char *line = NULL;
      size_t cap = 0;
      ssize_t n = getline(&line, &cap, stdin);
      if (n < 0)
          return 1;
      line[strcspn(line, "\n")] = '\0';
      char *copy = strdup(line);
      printf("%zd %s\n", n, copy);
      free(copy);
      free(line);
      return 0;
  }
  C
  printf 'switchyard\n' | cy-run .
````

````mistakes
Defining the macro after a header has been included. glibc reads the feature-test macros
once, the first time any of its headers includes `<features.h>`, so a `#define` below an
`#include` changes nothing:

```c
#include <stdio.h>
#define _GNU_SOURCE
#include <string.h>
```

```console
$ gcc -std=c23 late.c -o late
late.c: In function 'main':
late.c:7:23: error: implicit declaration of function 'memmem'; did you mean 'memset'? [-Wimplicit-function-declaration]
    7 |     const char *hit = memmem(hay, strlen(hay), "yard", 4);
      |                       ^~~~~~~
      |                       memset
late.c:7:23: error: initialization of 'char *' from 'int' makes pointer from integer without a cast [-Wint-conversion]
```

Put the `#define` on the first line of the file, or pass it with `-D` in the build, so no
header can run before it.

Believing the error is about the line it blames. The `int` to pointer message above points
at the assignment, but the real fault is that the function was never declared. When a
library function reports "implicit declaration", think feature-test macro and `-std`
before you think types.
````
