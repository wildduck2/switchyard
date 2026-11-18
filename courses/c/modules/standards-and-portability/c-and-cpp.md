---
id: c-and-cpp
title: "C and C++ in one header"
summary: "Write a header that both a C and a C++ compiler accept, link C code from C++ with extern \"C\", and know the places where the two languages part ways."
minutes: 18
objectives:
  - Wrap a header's declarations in extern "C" so C++ can link to C code
  - Explain why a C++ build reports an undefined reference for a function C defines
  - Name three things valid in C that C++ rejects, and write the header so neither breaks
sources:
  - title: "cppreference: Language linkage (extern \"C\")"
    url: https://en.cppreference.com/w/cpp/language/language_linkage
  - title: "GCC: Restricting pointer aliasing (__restrict in C++)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Restricted-Pointers.html
resources:
  - title: "C++ FAQ: Mixing C and C++ code"
    url: https://isocpp.org/wiki/faq/mixing-c-and-cpp
    kind: guide
    note: The reasoning behind extern "C" and the common pitfalls, from the C++ side.
---

Almost every C library you will meet is also used from C++. The compilers are
different programs, `gcc` and `g++`, reading different languages, so a header that serves
both has to be valid in the part where they overlap and has to tell the C++ compiler
how to call the C code. This lesson is the checklist for a header you can hand to either,
and an honest list of where C and C++ do not agree.

## Why C++ cannot link C by default

A C++ compiler gives functions names that include their parameter types, so that two
overloads `f(int)` and `f(double)` are different symbols. The scheme is called **name
mangling**. A C compiler uses the plain name. Look at the same function in each object
file. `stack.o` came from the C file. `use2.o` came from `use2.cpp`, a copy of the C++
user that includes a copy of the header with its `extern "C"` lines removed:

```console
$ nm stack.o | grep stack_len
0000000000000089 T stack_len
$ nm use2.o | grep stack_len
                 U _Z9stack_lenPK5stack
```

C defines `stack_len`. C++ went looking for `_Z9stack_lenPK5stack`, the name with the
parameter type encoded, and the two never meet. The linker says so:

```console
$ g++ -std=c++23 use2.cpp stack.o -o use2
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccbsvIyj.o: in function `main':
use2.cpp:(.text+0xe): undefined reference to `stack_new()'
/usr/bin/x86_64-linux-gnu-ld.bfd: use2.cpp:(.text+0x23): undefined reference to `stack_push(stack*, int)'
```

The compiler printed `stack_new()` with C++ parentheses and argument types in the message:
it was asking for a C++ function, and none was defined.

## extern "C": a switch only C++ understands

`extern "C" { ... }` tells a C++ compiler "give these declarations C linkage: no
mangling". C compilers do not know the syntax, so the header guards it with the macro
that only a C++ compiler defines, `__cplusplus`. A header both languages can include looks
like this:

```c
#ifndef STACK_H
#define STACK_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct stack stack;

stack *stack_new(void);
void stack_push(stack *s, int value);
int stack_pop(stack *s);
size_t stack_len(const stack *s);
void stack_free(stack *s);

#ifdef __cplusplus
}
#endif

#endif
```

The `#ifndef` guard keeps the header from being included twice, which both languages need.
The `extern "C"` opens before the declarations and closes after them, and both lines are
hidden from the C compiler. The `#include <stddef.h>` stays outside the braces so the
standard header is not given C linkage a second time. The implementation is a plain C
file, and the user is a C++ file:

```c
#include <stdlib.h>
#include "stack.h"

struct stack {
    int items[64];
    size_t len;
};

stack *stack_new(void) { return calloc(1, sizeof(stack)); }
void stack_push(stack *s, int value) { s->items[s->len++] = value; }
int stack_pop(stack *s) { return s->items[--s->len]; }
size_t stack_len(const stack *s) { return s->len; }
void stack_free(stack *s) { free(s); }
```

```c
#include <cstdio>
#include "stack.h"

int main() {
    stack *s = stack_new();
    stack_push(s, 7);
    stack_push(s, 9);
    size_t n = stack_len(s);
    int top = stack_pop(s);
    std::printf("len=%zu top=%d\n", n, top);
    stack_free(s);
    return 0;
}
```

```console
$ gcc -std=c23 -c stack.c
$ g++ -std=c++23 use.cpp stack.o -o use && ./use
len=2 top=9
```

Compile the C file with the C compiler and the C++ file with the C++ compiler, then link
them with `g++`, which knows to add the C++ library. The header on its own is accepted by
both front ends:

```console
$ echo '#include "stack.h"' > h.c && gcc -std=c23 -fsyntax-only h.c && echo "gcc ok"
gcc ok
$ cp h.c h.cpp && g++ -std=c++23 -fsyntax-only h.cpp && echo "g++ ok"
g++ ok
```

## Where C and C++ are different languages

`extern "C"` handles linkage. It does not make C syntax into C++. Three differences
show up in real headers and code. A short program has two of them at once:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int *p = malloc(4 * sizeof *p);
    printf("sizeof('a') = %zu\n", sizeof('a'));
#ifdef __cplusplus
    puts("language: C++");
#else
    puts("language: C");
#endif
    free(p);
    return 0;
}
```

```console
$ gcc -std=c23 both.c -o both && ./both
sizeof('a') = 4
language: C
$ g++ -std=c++23 both.cpp -o both
both.cpp: In function 'int main()':
both.cpp:5:20: error: invalid conversion from 'void*' to 'int*' [-fpermissive]
    5 |     int *p = malloc(4 * sizeof *p);
      |              ~~~~~~^~~~~~~~~~~~~~~~
      |                    |
      |                    void*
```

First, C++ will not convert a `void *` to another pointer type without a cast, and C does,
which is why `int *p = malloc(...)` is idiomatic C and an error in C++. Second, a
character constant like `'a'` has type `int` in C and `char` in C++. With the cast added
so it compiles, the program shows it:

```console
$ g++ -std=c++23 both.cpp -o both && ./both
sizeof('a') = 1
language: C++
$ clang -std=c23 both.c -o both && ./both
sizeof('a') = 4
language: C
$ clang++ -std=c++23 both.cpp -o both && ./both
sizeof('a') = 1
language: C++
```

Clang and GCC agree because the languages disagree. The third difference is in
declarations. `restrict` is a C keyword and not a C++ one, so a prototype that uses it
breaks as soon as C++ includes the header:

```console
$ g++ -std=c++23 -fsyntax-only r2.cpp
In file included from r2.cpp:1:
r.h:3:30: error: expected ',' or '...' before 'dst'
    3 | void copy_ints(int *restrict dst, const int *restrict src, unsigned n);
      |                              ^~~
$ clang++ -std=c++23 -fsyntax-only r2.cpp
In file included from r2.cpp:1:
./r.h:3:30: error: expected ')'
    3 | void copy_ints(int *restrict dst, const int *restrict src, unsigned n);
      |                              ^
```

The fix is a macro that picks each language's spelling. C++ compilers accept the
non-standard `__restrict` as an extension, and it means the same thing:

```c
#ifdef __cplusplus
#define RESTRICT __restrict
extern "C" {
#else
#define RESTRICT restrict
#endif

void copy_ints(int *RESTRICT dst, const int *RESTRICT src, unsigned n);

#ifdef __cplusplus
}
#endif
```

```console
$ gcc -std=c23 -fsyntax-only r.c && echo "gcc ok"
gcc ok
$ g++ -std=c++23 -fsyntax-only r2.cpp && echo "g++ ok"
g++ ok
$ clang++ -std=c++23 -fsyntax-only r2.cpp && echo "clang++ ok"
clang++ ok
```

The same idea, one spelling per language behind a macro, handles other gaps. In the
other direction, these C features are not C++ and stay out of a shared header:
variable length arrays, compound literals like `(struct p){1, 2}`, and `_Generic`.
Compilers accept some of them as extensions, so only building the header with both
compilers proves it is shared. The macro
`__cplusplus` also tells you which C++ you have, `202302L` for C++23 and `201703L` for
C++17.

```quiz
id: cpp-why-extern
question: "A C++ file calls a function defined in a C file and fails with `undefined reference to 'stack_new()'`. What fixes it?"
options:
  - text: "Declare the function inside `extern \"C\"`, guarded by `#ifdef __cplusplus`, so C++ looks for the unmangled name."
    correct: true
    why: "C++ asked for a mangled name. extern \"C\" gives the declaration C linkage and the plain symbol name."
  - text: "Add `-std=c++23` to the link command."
    why: "The language standard does not change how names are mangled for a C function."
  - text: "Compile the C file with `g++` and keep the header unchanged."
    why: "That compiles the C code as C++ and often fails on valid C, such as the malloc assignment."
  - text: "Rename the function in the C file."
    why: "The names already match. The problem is that C++ decorates the name it searches for."
explain: "Name mangling makes C++ look for a decorated symbol, so a header shared with C declares its functions inside extern \"C\", hidden from C by `__cplusplus`."
```

```quiz
id: cpp-trace-char
question: "The same file prints `sizeof('a')`. What does it print under `gcc -std=c23` and under `g++ -std=c++23`?"
options:
  - text: "4 under gcc and 1 under g++."
    correct: true
    why: "A character constant has type int in C (4 bytes here) and type char in C++ (1 byte)."
  - text: "1 under both."
    why: "That is C++'s answer. In C the constant is an int."
  - text: "4 under both."
    why: "That is C's answer. In C++ the constant is a char."
  - text: "It fails to compile under g++ because of the quote."
    why: "It compiles in both. Only the value of the result differs."
explain: "In C a character constant is an `int`, so its size is 4 here. In C++ it is a `char`, so its size is 1."
```

```quiz
id: cpp-which-macro
question: "Which preprocessor test is true only when a C++ compiler is reading the file?"
options:
  - text: "`#ifdef __cplusplus`"
    correct: true
    why: "Every C++ compiler defines __cplusplus, and no C compiler does."
  - text: "`#ifdef __STDC__`"
    why: "A C compiler defines __STDC__, and many C++ compilers do as well, so it does not tell them apart."
  - text: "`#ifdef __STRICT_ANSI__`"
    why: "That reports a strict dialect flag for either language."
  - text: "`#if __STDC_VERSION__ >= 202311L`"
    why: "That tests for C23. A C++ compiler does not define it."
explain: "`__cplusplus` is defined by C++ compilers only, which is why extern \"C\" and other C++-specific lines hide behind it."
```

## Make a header both languages accept

The starter's header works for C only. A C user and a C++ user both include it, and the C++
build fails. Fix the one header so the C code, the C user and the C++ user all build and
run.

````task
id: shared-header
title: Make stack.h usable from C and C++
goal: |
  In `~/lab/standards-and-portability/header`, `stack.h` declares a C stack library. The
  C file and `user.c` build, but `user.cpp` does not. Edit only `stack.h` so that all
  three build with `-Wall -Wextra -Werror` (the C files as C23, the C++ file as C++23)
  and print `c: len=2 top=9` and `cpp: len=2 top=9`. Keep the include guard.
hints:
  - "There are two problems: the C++ build cannot find the C functions, and one prototype uses a C-only keyword."
  - "Wrap the declarations in `#ifdef __cplusplus` / `extern \"C\" {` / `#endif`, and the closing brace the same way."
  - "Replace `restrict` in the prototype with a `RESTRICT` macro: `__restrict` for C++ and `restrict` for C."
folder: /home/learner/lab/standards-and-portability/header
setup: |
  mkdir -p /home/learner/lab/standards-and-portability/header
  cd /home/learner/lab/standards-and-portability/header
  [ -f stack.h ] || cat > stack.h <<'C'
  #ifndef STACK_H
  #define STACK_H

  #include <stddef.h>

  typedef struct stack stack;

  stack *stack_new(void);
  void stack_fill(stack *s, const int *restrict src, size_t n);
  int stack_pop(stack *s);
  size_t stack_len(const stack *s);
  void stack_free(stack *s);

  #endif
  C
  [ -f stack.c ] || cat > stack.c <<'C'
  #include <stdlib.h>
  #include "stack.h"

  struct stack {
      int items[64];
      size_t len;
  };

  stack *stack_new(void) { return calloc(1, sizeof(stack)); }

  void stack_fill(stack *s, const int *restrict src, size_t n) {
      for (size_t i = 0; i < n; i++)
          s->items[s->len++] = src[i];
  }

  int stack_pop(stack *s) { return s->items[--s->len]; }
  size_t stack_len(const stack *s) { return s->len; }
  void stack_free(stack *s) { free(s); }
  C
  [ -f user.c ] || cat > user.c <<'C'
  #include <stdio.h>
  #include "stack.h"

  int main(void) {
      int data[] = {7, 9};
      stack *s = stack_new();
      stack_fill(s, data, 2);
      size_t n = stack_len(s);
      int top = stack_pop(s);
      printf("c: len=%zu top=%d\n", n, top);
      stack_free(s);
      return 0;
  }
  C
  [ -f user.cpp ] || cat > user.cpp <<'C'
  #include <cstdio>
  #include "stack.h"

  int main() {
      int data[] = {7, 9};
      stack *s = stack_new();
      stack_fill(s, data, 2);
      size_t n = stack_len(s);
      int top = stack_pop(s);
      std::printf("cpp: len=%zu top=%d\n", n, top);
      stack_free(s);
      return 0;
  }
  C
checks:
  - name: the C library, the C user and the C++ user all build and run
    run: |
      cd /home/learner/lab/standards-and-portability/header && gcc -std=c23 -Wall -Wextra -Werror -c stack.c -o stack.o 2>&1 && gcc -std=c23 -Wall -Wextra -Werror user.c stack.o -o cuser 2>&1 && g++ -std=c++23 -Wall -Wextra -Werror user.cpp stack.o -o cppuser 2>&1 && ./cuser && ./cppuser
    expect: |
      c: len=2 top=9
      cpp: len=2 top=9
  - name: the header guards against double inclusion in both languages
    run: |
      cd /home/learner/lab/standards-and-portability/header && printf '#include "stack.h"\n#include "stack.h"\n' > twice.in && gcc -x c -std=c23 -I. -fsyntax-only twice.in 2>/dev/null && g++ -x c++ -std=c++23 -I. -fsyntax-only twice.in 2>/dev/null && echo both
    expect: both
solution: |
  cd /home/learner/lab/standards-and-portability/header
  cat > stack.h <<'C'
  #ifndef STACK_H
  #define STACK_H

  #include <stddef.h>

  #ifdef __cplusplus
  #define RESTRICT __restrict
  extern "C" {
  #else
  #define RESTRICT restrict
  #endif

  typedef struct stack stack;

  stack *stack_new(void);
  void stack_fill(stack *s, const int *RESTRICT src, size_t n);
  int stack_pop(stack *s);
  size_t stack_len(const stack *s);
  void stack_free(stack *s);

  #ifdef __cplusplus
  }
  #endif

  #endif
  C
  gcc -std=c23 -Wall -Wextra -Werror -c stack.c -o stack.o
  gcc -std=c23 -Wall -Wextra -Werror user.c stack.o -o cuser
  g++ -std=c++23 -Wall -Wextra -Werror user.cpp stack.o -o cppuser
  ./cuser
  ./cppuser
````

````mistakes
Leaving out `extern "C"`. The C++ link fails with the C++ spelling of the function you
meant, with parentheses and argument types in it:

```console
$ g++ -std=c++23 use2.cpp stack.o -o use2
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccbsvIyj.o: in function `main':
use2.cpp:(.text+0xe): undefined reference to `stack_new()'
```

Seeing `stack_new()` where the C name is `stack_new` is the sign: C++ mangled the name
it looked for.

Writing C in a header and assuming C++ will take it. `int *p = malloc(...)` and the
`restrict` keyword are both fine in C and errors in C++:

```console
$ g++ -std=c++23 both.cpp -o both
both.cpp:5:20: error: invalid conversion from 'void*' to 'int*' [-fpermissive]
```

Keep implementation code in `.c` files and keep the shared header to declarations, with
a macro for anything the languages spell differently.
````
