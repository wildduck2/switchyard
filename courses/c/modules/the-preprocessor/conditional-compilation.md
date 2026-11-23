---
id: conditional-compilation
title: Conditional compilation
summary: Compile different code for different builds with #if, #ifdef and C23's #elifdef, probe for a header with __has_include, and read the standard in effect from a feature-test macro.
minutes: 16
objectives:
  - Select code at compile time with #if, #ifdef, #else and C23's #elifdef
  - Probe for a header before including it with __has_include, and branch on __STDC_VERSION__
  - Explain why #if on an undefined macro silently evaluates to 0, and catch it with -Wundef
sources:
  - title: "cppreference: Conditional inclusion"
    url: https://en.cppreference.com/w/c/preprocessor/conditional
  - title: "N3220 (C23 working draft): 6.10.1 Conditional inclusion"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "GCC: Conditional Syntax"
    url: https://gcc.gnu.org/onlinedocs/cpp/Conditional-Syntax.html
resources:
  - title: "cppreference: __has_include"
    url: https://en.cppreference.com/w/c/preprocessor/include
    kind: reference
    note: The standard header-probe operator, with the rules for when it is usable.
---

One source file often has to build in more than one way, such as a debug build that logs
and a release build that does not, or a program that uses a newer header when the system
has it and a fallback when it does not. The preprocessor decides which lines the compiler
even sees. A *conditional directive* keeps or drops a block of text before compilation, so
the code you excluded is not compiled at all, not merely skipped at run time. This is how
one file targets several configurations without carrying all of them into every binary.

## `#if`, `#ifdef` and C23's `#elifdef`

A conditional block opens with `#if`, `#ifdef` or `#ifndef`, may have `#elif` and `#else`
branches, and closes with `#endif`. `#ifdef NAME` keeps its branch when `NAME` is defined,
and `#if expr` keeps it when the constant integer expression is non-zero. C23 adds
`#elifdef` and `#elifndef`, the natural "else if defined" that older C made you spell as
`#elif defined(...)`. This file, `cond.c`, picks a bind address in three ways and turns a
trace line on or off:

```c
#include <stdio.h>

#if defined(USE_IPV6)
  #define BIND_ADDR "::1"
#elifdef USE_LOOPBACK
  #define BIND_ADDR "127.0.0.1"
#else
  #define BIND_ADDR "0.0.0.0"
#endif

int main(void) {
    printf("binding to %s\n", BIND_ADDR);
#ifdef TRACE
    printf("trace: build with TRACE defined\n");
#endif
    return 0;
}
```

You set these macros from the command line without touching the source. `-DNAME` defines
`NAME` as 1, and `-DNAME=value` gives it a value. The default build takes the `#else`:

```console
$ gcc -std=c23 -Wall -Wextra cond.c -o prog
$ ./prog
binding to 0.0.0.0
```

Define `USE_LOOPBACK` and `TRACE`, and two branches change at once:

```console
$ gcc -std=c23 -Wall -Wextra -DUSE_LOOPBACK -DTRACE cond.c -o prog
$ ./prog
binding to 127.0.0.1
trace: build with TRACE defined
```

```console
$ gcc -std=c23 -Wall -Wextra -DUSE_IPV6 cond.c -o prog
$ ./prog
binding to ::1
```

`#elifdef USE_LOOPBACK` reads as plainly as it behaves, as else, if `USE_LOOPBACK` is
defined. Before C23 you wrote `#elif defined(USE_LOOPBACK)`, which still works and which
you will still see. `#elifdef` is the shorter C23 spelling for the common case.

## `__has_include` and feature-test macros

Sometimes the question is not whether the build defined a flag but whether this system has
a header at all. `__has_include(<header>)` answers it in a `#if`. It is 1 when the header
could be included and 0 when it could not, so you can set a capability macro before you try
to use the header. And every C compiler defines `__STDC_VERSION__` to the standard it is
compiling, so code can require the edition that has a feature, as `hasinc.c` does:

```c
#include <stdio.h>

#if __has_include(<threads.h>)
  #define HAVE_THREADS 1
#else
  #define HAVE_THREADS 0
#endif

#if __has_include(<pthread_np.h>)
  #define HAVE_PTHREAD_NP 1
#else
  #define HAVE_PTHREAD_NP 0
#endif

int main(void) {
    printf("threads.h present:     %d\n", HAVE_THREADS);
    printf("pthread_np.h present:  %d\n", HAVE_PTHREAD_NP);
#if __STDC_VERSION__ >= 202311L
    printf("compiling as C23 or newer\n");
#else
    printf("older than C23\n");
#endif
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra hasinc.c -o prog
$ ./prog
threads.h present:     1
pthread_np.h present:  0
compiling as C23 or newer
```

The standard library on this system has `<threads.h>` but not the BSD-only
`<pthread_np.h>`, and `__has_include` reports each correctly. Compile the same file as C17
and only the version branch changes, because `__STDC_VERSION__` is now the older number:

```console
$ gcc -std=c17 -Wall -Wextra hasinc.c -o prog
$ ./prog
threads.h present:     1
pthread_np.h present:  0
older than C23
```

`202311L` is C23's value of `__STDC_VERSION__`, the same number you saw in the first
module. A macro like `HAVE_THREADS`, which a build sets to say what the platform supports,
is a *feature-test macro*. Probing with `__has_include` and `__STDC_VERSION__` is how you
set one from what the compiler and system really offer, instead of guessing.

```quiz
id: elifdef-trace
question: "In the bind-address file, you build with `-DUSE_LOOPBACK -DUSE_IPV6`. What is `BIND_ADDR`?"
options:
  - text: '`"::1"`, because `#if defined(USE_IPV6)` is the first branch and it is taken.'
    correct: true
    why: "The chain stops at the first true branch. `USE_IPV6` is tested first, so the later `#elifdef` is never reached."
  - text: '`"127.0.0.1"`, because `#elifdef USE_LOOPBACK` wins.'
    why: "An `#elifdef` is considered only if every earlier branch was false, and the `USE_IPV6` branch already matched."
  - text: '`"0.0.0.0"`, the `#else`.'
    why: "The `#else` is kept only when no `#if` or `#elifdef` matched, and here the first branch did."
  - text: "It fails to compile because two flags are defined."
    why: "Defining both is allowed, and the chain takes the first true branch."
explain: "A chain of `#if`, `#elifdef` and `#else` keeps only the first matching branch. `USE_IPV6` is tested first, so `BIND_ADDR` is `\"::1\"` regardless of `USE_LOOPBACK`."
```

```quiz
id: has-include-value
question: "On a system that has no `<endian.h>`, what is `#if __has_include(<endian.h>)`?"
options:
  - text: "0, so the `#if` branch is skipped and any `#else` is taken."
    correct: true
    why: "`__has_include` is 0 when the header could not be included, so the block is dropped."
  - text: "A compile error, because the header is missing."
    why: "`__has_include` reports absence as 0. It does not include the header, so there is no error."
  - text: "1, because the macro always succeeds."
    why: "It is 1 only when the header is available, and here it is 0."
  - text: "Undefined, because the header is not there."
    why: "The result is defined, 0 for an unavailable header and 1 for an available one."
explain: "`__has_include` evaluates to 1 when the named header could be included and 0 otherwise, so a missing header gives 0 and the branch is skipped instead of failing."
```

## Detect features at compile time

```task
id: feature-probe
title: Report the platform and standard the build sees
goal: |
  In `~/lab/the-preprocessor/probe`, write `main.c` that reports two facts about the build,
  each probed at compile time, never hard-coded. Print `threads: yes` when
  `<threads.h>` is available (use `__has_include`) and `threads: no` otherwise, then print
  `standard: c23` when `__STDC_VERSION__` is at least `202311L` and `standard: older`
  otherwise. On this sandbox, built as C23, it must print exactly:

  ```
  threads: yes
  standard: c23
  ```
hints:
  - "`#if __has_include(<threads.h>)` sets one macro to the string `\"yes\"`, and the `#else` sets it to `\"no\"`."
  - "`#if __STDC_VERSION__ >= 202311L` selects the `c23` line, and the `#else` prints `older`."
  - "The default build here is C23, so both probes take their first branch."
folder: /home/learner/lab/the-preprocessor/probe
setup: |
  mkdir -p /home/learner/lab/the-preprocessor/probe
  cd /home/learner/lab/the-preprocessor/probe
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>

  int main(void) {
      printf("threads: no\n");
      printf("standard: older\n");
      return 0;
  }
  M
checks:
  - name: both facts come from compile-time probes, not hard-coded text
    run: cy-run /home/learner/lab/the-preprocessor/probe
    expect: |-
      threads: yes
      standard: c23
solution: |
  cd /home/learner/lab/the-preprocessor/probe
  cat > main.c <<'C'
  #include <stdio.h>

  #if __has_include(<threads.h>)
    #define CAP "yes"
  #else
    #define CAP "no"
  #endif

  int main(void) {
      printf("threads: %s\n", CAP);
  #if __STDC_VERSION__ >= 202311L
      printf("standard: c23\n");
  #else
      printf("standard: older\n");
  #endif
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
`#if` evaluates a constant expression, and in that expression any identifier that is not a
defined macro is replaced by `0`. That rule is convenient, and it hides typos. This
`undef.c` misspells the macro as `ENABLE_CACH`:

```c
#include <stdio.h>

#define ENABLE_CACHE 1

int main(void) {
#if ENABLE_CACH          /* typo: missing E */
    puts("cache on");
#else
    puts("cache off");
#endif
    return 0;
}
```

The preprocessor does not complain. It treats the unknown name as 0 and takes the
`#else`:

```console
$ gcc -std=c23 -Wall -Wextra undef.c -o prog
$ ./prog
cache off
```

The cache you meant to enable is off, and nothing told you. Turn on `-Wundef` and the
preprocessor points at the undefined name, on both compilers. GCC:

```console
$ gcc -std=c23 -Wall -Wextra -Wundef undef.c -o prog
undef.c: In function 'main':
undef.c:6:5: warning: 'ENABLE_CACH' is not defined, evaluates to '0' [-Wundef]
    6 | #if ENABLE_CACH          /* typo: missing E */
      |     ^~~~~~~~~~~
```

Clang, nearly word for word:

```console
$ clang -std=c23 -Wall -Wextra -Wundef undef.c -o prog
undef.c:6:5: warning: 'ENABLE_CACH' is not defined, evaluates to 0 [-Wundef]
    6 | #if ENABLE_CACH          /* typo: missing E */
      |     ^
1 warning generated.
```

`-Wundef` is not in `-Wall` or `-Wextra`, because treating an undefined macro as 0 is legal
and sometimes intended. When a `#if` branch is mysteriously never taken, build once with
`-Wundef` to see every name the preprocessor silently read as 0. Switching to `#ifdef` does
not help with a typo, because a misspelled name is just as undefined there, and `-Wundef`
does not check `#ifdef` at all.
````
