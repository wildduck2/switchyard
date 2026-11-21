---
id: variadic-macros
title: Variadic macros
summary: Write a macro that takes a variable number of arguments with __VA_ARGS__, and use C23's __VA_OPT__ to drop the comma that breaks the zero-argument call.
minutes: 15
objectives:
  - Write a function-like macro that forwards a variable argument list with __VA_ARGS__
  - Use __VA_OPT__ to emit a token only when variadic arguments are present
  - Recognize the trailing-comma error and why __VA_OPT__ replaces the old GNU `,##` trick
sources:
  - title: "cppreference: Variadic macros"
    url: https://en.cppreference.com/w/c/preprocessor/replace
  - title: "N3220 (C23 working draft): 6.10.4 Macro replacement"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "GCC: Variadic Macros"
    url: https://gcc.gnu.org/onlinedocs/cpp/Variadic-Macros.html
resources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
    kind: book
    note: Covers variadic macros alongside the variadic functions they usually wrap.
---

A logging macro wants to work in two ways, as `LOG("port %d open", 8080)` with a format
and arguments, and as `LOG("ready")` with a bare message and nothing else. A *variadic
macro*, one whose parameter list ends in `...`, accepts both. The `...` captures zero or
more trailing arguments, and the macro body refers to them as `__VA_ARGS__`. The whole
difficulty is the word zero. A comma that separates the format from the arguments is
correct when arguments follow and wrong when none do, and C23's `__VA_OPT__` exists to
settle exactly that comma. C23 is also the first standard that allows zero arguments for
the `...` at all.

## `__VA_ARGS__`: forwarding the extra arguments

Put `...` last in the parameter list, and write `__VA_ARGS__` in the body where the
captured arguments should go. The `LOG` in `naive.c` prefixes every line and forwards the
rest to `printf`:

```c
#include <stdio.h>

#define LOG(fmt, ...) printf("[log] " fmt "\n", __VA_ARGS__)

int main(void) {
    LOG("connected to %s:%d", "db", 5432);
    LOG("handshake complete");
    return 0;
}
```

The `"[log] " fmt "\n"` relies on adjacent string literals joining into one, so the format
string gains a prefix and a newline at compile time. This is what the preprocessor makes of
both calls:

```console
$ gcc -E naive.c | tail -n 5
int main(void) {
    printf("[log] " "connected to %s:%d" "\n", "db", 5432);
    printf("[log] " "handshake complete" "\n", );
    return 0;
}
```

The first call is fine. The second is broken. With no variadic arguments, `__VA_ARGS__` is
empty, and the comma the body wrote before it now has nothing after it, so the line ends
`"\n", )`. That is not a `printf` call anyone can compile:

```console
$ gcc -std=c23 -Wall -Wextra -pedantic naive.c -o prog
naive.c: In function 'main':
naive.c:3:60: error: expected expression before ')' token
    3 | #define LOG(fmt, ...) printf("[log] " fmt "\n", __VA_ARGS__)
      |                                                            ^
naive.c:7:5: note: in expansion of macro 'LOG'
    7 |     LOG("handshake complete");
      |     ^~~
```

The error points at the macro definition's comma and tells you, through the note, which
call triggered it. The macro is fine for calls that pass arguments and fails for the one
that does not. You need the comma to appear only when something follows it.

## `__VA_OPT__`: the comma, only when needed

C23 adds `__VA_OPT__(content)`. The content inside the parentheses is emitted only if
`__VA_ARGS__` is non-empty, and if the variadic part is empty, `__VA_OPT__(...)` expands to
nothing. Move the separating comma inside it, as `vaopt.c` does, and the comma disappears
exactly when there are no arguments to separate:

```c
#include <stdio.h>

#define LOG(fmt, ...) printf("[log] " fmt "\n" __VA_OPT__(,) __VA_ARGS__)

int main(void) {
    LOG("connected to %s:%d", "db", 5432);
    LOG("handshake complete");
    return 0;
}
```

```console
$ gcc -E vaopt.c | tail -n 5
int main(void) {
    printf("[log] " "connected to %s:%d" "\n" , "db", 5432);
    printf("[log] " "handshake complete" "\n" );
    return 0;
}
```

The first line kept its comma, because arguments follow, and the second dropped it,
because none do. Both are valid calls now:

```console
$ gcc -std=c23 -Wall -Wextra -pedantic vaopt.c -o prog
$ ./prog
[log] connected to db:5432
[log] handshake complete
```

`__VA_OPT__` is the standard answer to the empty variadic part, and its one job is to make
a token, almost always the comma, depend on there being variadic arguments.

```quiz
id: va-opt-empty
question: "With `#define EMIT(first, ...) f(first __VA_OPT__(,) __VA_ARGS__)`, what does `EMIT(x)` expand to?"
options:
  - text: "`f(x )`, because `__VA_OPT__(,)` and the empty `__VA_ARGS__` both vanish."
    correct: true
    why: "No variadic arguments, so `__VA_OPT__(,)` expands to nothing and `__VA_ARGS__` is empty."
  - text: "`f(x, )`, keeping the comma."
    why: "`__VA_OPT__` emits its content only when variadic arguments are present, and here there are none."
  - text: "`f(x,)` with the comma but no space."
    why: "The comma lives inside `__VA_OPT__`, which expands to nothing when the variadic part is empty."
  - text: "It is a compile error from the empty `...`."
    why: "In C23 a variadic macro may be called with zero variadic arguments, and `__VA_OPT__` is the tool for it."
explain: "`EMIT(x)` passes no variadic arguments, so `__VA_OPT__(,)` yields nothing and `__VA_ARGS__` is empty, leaving `f(x )`. `EMIT(x, 1, 2)` would keep the comma and give `f(x , 1, 2)`."
```

```quiz
id: va-naive-fail
question: "With `#define LOG(fmt, ...) printf(fmt \"\\n\", __VA_ARGS__)`, which call fails to compile?"
options:
  - text: "`LOG(\"ready\")`, because its expansion ends `\"\\n\", )`, a comma with nothing after it."
    correct: true
    why: "No variadic arguments, so the hard-coded comma before `__VA_ARGS__` has nothing to separate."
  - text: "`LOG(\"got %d\", n)`, because `n` is not a string."
    why: "That call passes an argument after the comma, so it expands to a valid `printf` call."
  - text: "Both calls fail."
    why: "Only the zero-argument call leaves a comma with nothing after it. The call with an argument is fine."
  - text: "Neither, because both compile."
    why: "The zero-argument call ends with `, )` and does not compile."
explain: "The unconditional comma breaks only the call with no variadic arguments, where it has nothing after it. `__VA_OPT__(,)` drops the comma in exactly that case."
```

## Write a log macro that handles the bare message

```task
id: log-macro
title: A log macro with an optional argument list
goal: |
  In `~/lab/the-preprocessor/logmac`, finish `log.h` so `LOG` works both with format
  arguments and without any. The starter writes an unconditional comma before
  `__VA_ARGS__`, so `LOG("ready")` fails to compile. Use `__VA_OPT__` so the comma appears
  only when arguments follow. `main.c` calls it both ways and must print exactly:

  ```
  port 8080 open
  ready
  ```
hints:
  - "Put the separator inside `__VA_OPT__`, as in `fmt \"\\n\" __VA_OPT__(,) __VA_ARGS__`."
  - "`__VA_OPT__(,)` expands to a comma only when the variadic part is non-empty."
  - "Adjacent string literals join, so `fmt \"\\n\"` adds the newline to the caller's format."
folder: /home/learner/lab/the-preprocessor/logmac
setup: |
  mkdir -p /home/learner/lab/the-preprocessor/logmac
  cd /home/learner/lab/the-preprocessor/logmac
  [ -f log.h ] || cat > log.h <<'H'
  #include <stdio.h>
  #define LOG(fmt, ...) printf(fmt "\n", __VA_ARGS__)
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include "log.h"
  int main(void) {
      LOG("port %d open", 8080);
      LOG("ready");
      return 0;
  }
  M
checks:
  - name: the macro compiles and prints both the formatted and the bare line
    run: cy-run /home/learner/lab/the-preprocessor/logmac
    expect: |-
      port 8080 open
      ready
solution: |
  cd /home/learner/lab/the-preprocessor/logmac
  cat > log.h <<'H'
  #include <stdio.h>
  #define LOG(fmt, ...) printf(fmt "\n" __VA_OPT__(,) __VA_ARGS__)
  H
  cy-run /home/learner/lab/the-preprocessor/logmac
```

````mistakes
Before C23, GCC solved the empty case with an extension, where a `##` between the comma
and `__VA_ARGS__` deletes the comma when the arguments are empty. You will still meet
`printf(fmt "\n", ##__VA_ARGS__)` in older code. It works, but it is not standard C, and
the two compilers disagree about it. Here is `gnucomma.c`:

```c
#include <stdio.h>

#define LOG(fmt, ...) printf("[log] " fmt "\n", ##__VA_ARGS__)

int main(void) {
    LOG("port %d open", 8080);
    LOG("ready");
    return 0;
}
```

GCC accepts it silently even under `-pedantic`:

```console
$ gcc -std=c23 -Wall -Wextra -pedantic gnucomma.c -o prog
```

Clang, with the same flags, warns that you are relying on a non-standard extension, once
for each call:

```console
$ clang -std=c23 -Wall -Wextra -pedantic gnucomma.c -o prog
gnucomma.c:3:49: warning: token pasting of ',' and __VA_ARGS__ is a GNU extension [-Wgnu-zero-variadic-macro-arguments]
    3 | #define LOG(fmt, ...) printf("[log] " fmt "\n", ##__VA_ARGS__)
      |                                                 ^
gnucomma.c:3:47: warning: token pasting of ',' and __VA_ARGS__ is a GNU extension [-Wgnu-zero-variadic-macro-arguments]
    3 | #define LOG(fmt, ...) printf("[log] " fmt "\n", ##__VA_ARGS__)
      |                                               ^
2 warnings generated.
```

The first warning, at column 49, comes from the call with an argument, and the second, at
the `##` in column 47, from the empty call. The silence from GCC is the trap. Code that
relies on `,##__VA_ARGS__` compiles cleanly for you and then warns, or fails a build that
uses `-Werror`, for someone on Clang. In C23 you no longer need the extension at all. Write
`__VA_OPT__(,)` and both compilers accept it with no warning, because it is the language's
own answer instead of one compiler's.
````
