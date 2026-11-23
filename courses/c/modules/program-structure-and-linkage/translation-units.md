---
id: translation-units
title: Translation units
summary: "A C program is not one file the compiler reads at once. It is several translation units compiled on their own, each knowing only what it was told, joined into one program by the linker."
minutes: 14
objectives:
  - Define a translation unit and name what the compiler sees when it compiles one
  - Read the defined and undefined symbols of an object file with nm
  - Explain how several separately compiled units become one program
sources:
  - title: "cppreference: Phases of translation"
    url: https://en.cppreference.com/w/c/language/translation_phases
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "nm(1)"
    url: https://man7.org/linux/man-pages/man1/nm.1.html
resources:
  - title: "GCC: Options for Directory Search"
    url: https://gcc.gnu.org/onlinedocs/gcc/Directory-Options.html
    kind: reference
    note: How the compiler finds the headers a unit includes, which shapes what each unit sees.
---

In many languages, the runtime or the build tool reads every file of a program and
resolves the names between them for you. C does not work that way. The compiler reads
one source file at a time, compiles it with no knowledge of any other, and leaves a list
of the names it could not find. Only at the very end does the linker put the pieces
together. The unit the compiler sees has a name, and understanding it explains almost
every structural error you will meet in this module.

## One unit is one preprocessed source file

A *translation unit* is what the compiler compiles in one go, a single `.c` file after
the preprocessor has run on it, with every `#include` pasted in and every macro expanded.
The compiler never sees your project. It sees one translation unit, start to finish, and
nothing else. Two units compiled in the same `gcc` command still know nothing about each
other during compilation. Each is turned into an *object file*, a `.o` holding that
unit's machine code plus a table of names.

Here is a small program split the way C wants it. A scanner counts the tokens in a line
of text, where whitespace separates the tokens. The header `scan.h` states what the
scanner offers:

```c
long count_tokens(const char *text);
```

The scanner itself lives in `scan.c`:

```c
#include "scan.h"

long count_tokens(const char *text) {
    long tokens = 0;
    int in_token = 0;
    for (const char *p = text; *p; p++) {
        if (*p == ' ' || *p == '\n' || *p == '\t') {
            in_token = 0;
        } else if (!in_token) {
            in_token = 1;
            tokens++;
        }
    }
    return tokens;
}
```

And `main.c` uses it, knowing the scanner only through the header:

```c
#include <stdio.h>
#include "scan.h"

int main(void) {
    const char *line = "GET /index.html HTTP/1.1";
    printf("%ld tokens\n", count_tokens(line));
    return 0;
}
```

`main.c` and `scan.c` are two translation units. When `main.c` is compiled, the
compiler has read `scan.h`, so it knows `count_tokens` returns `long` and takes a
`const char *`, but it has never seen the body in `scan.c`. That body is in the other
unit, compiled separately.

## What a compiled unit knows and does not know

Compile each unit on its own with `-c`, which stops at the object file:

```console
$ gcc -std=c23 -Wall -Wextra -c main.c
$ gcc -std=c23 -Wall -Wextra -c scan.c
$ ls *.o
main.o	scan.o
```

`nm` lists the names in an object file. Read `main.o` first:

```console
$ nm main.o
                 U count_tokens
0000000000000000 T main
                 U printf
```

Each line is a *symbol*, a name with a kind and sometimes an address. `T main` means
this unit defines `main`. The `T` stands for the text section, where code lives, and the
number is its offset there. `U count_tokens` and `U printf` are *undefined* symbols,
names this unit uses but does not contain. The compiler wrote a call to each and left the
address blank, because neither body is in this unit. `count_tokens` is in `scan.c`, and
`printf` is in the C standard library.

Now `scan.c`, the other side of the same hole:

```console
$ nm scan.o
0000000000000000 T count_tokens
```

`scan.o` defines `count_tokens`, with a `T`, and needs nothing from anyone, so it has no
`U` lines. The `U count_tokens` in `main.o` and the `T count_tokens` in `scan.o` are the
two ends that the linker will join. That pairing, a `U` in one unit matched to a `T` in
another, is what linking means.

## Joining the units into a program

Hand both object files to `gcc` with no stage flag and it runs the linker, which
resolves every `U` to a real address:

```console
$ gcc main.o scan.o -o scan
$ ./scan
3 tokens
```

The `U count_tokens` in `main.o` now points at the `T` in `scan.o`, and `U printf`
points into the C library, which the linker adds for you. The result is one executable.
The one-line form `gcc main.c scan.c -o scan` does the same thing, running the compiler
twice, once for each translation unit, and the linker once. It only hides the `.o` files
in between. The division is the same either way, with units compiled in isolation and
linked at the end.

```quiz
id: what-is-a-tu
question: What exactly does the compiler process as one translation unit?
options:
  - text: One source file after the preprocessor has pasted in its includes and expanded its macros.
    correct: true
    why: A translation unit is a single preprocessed source file, and that is the whole input to one compile.
  - text: Every `.c` file in the project, read together so names resolve.
    why: The compiler reads one unit at a time and knows nothing of the others. The linker joins them.
  - text: The header file, which the compiler compiles and the sources then import.
    why: Headers are not compiled on their own. They are pasted into a `.c` file, which is the unit.
  - text: The final executable, disassembled back into C.
    why: That is the linker's output, not the compiler's input. The input is one preprocessed source.
explain: "A translation unit is one `.c` file after preprocessing. The compiler sees exactly that and nothing else, which is why it cannot know a body that lives in another unit."
```

```quiz
id: trace-nm
question: "`nm main.o` shows `U count_tokens` and `T main`, and `nm scan.o` shows `T count_tokens`. What does linking them do?"
options:
  - text: It matches the `U count_tokens` in `main.o` to the `T count_tokens` in `scan.o`, filling in the address.
    correct: true
    why: A `U` is a name the unit borrows, and the linker resolves it to the `T` that defines it.
  - text: It recompiles `scan.c` so `main.o` can see the body.
    why: Linking does not recompile. It joins already-compiled objects by matching names.
  - text: It fails, because two object files both mention `count_tokens`.
    why: One mentions it as undefined, `U`, and the other defines it, `T`, which is the normal case.
  - text: Nothing, since `main.o` already has an address for `count_tokens`.
    why: "`U` means there is no address yet, and supplying it is the linker's job."
explain: "`U` is a borrowed name and `T` is a defined one. The linker's work is pairing each `U` with the matching `T`, here across the two units."
```

## Build it as two units

```task
id: two-units
title: Split a scanner into two translation units
goal: |
  In `~/lab/program-structure-and-linkage/scanner`, build the three-file program from
  this lesson:

  - `scan.h` declares `long count_tokens(const char *text);`
  - `scan.c` defines it, counting the runs of non-whitespace characters, where spaces,
    tabs and newlines separate tokens.
  - `main.c` includes `<stdio.h>` and `"scan.h"` and prints exactly:

    ```
    3 tokens
    ```

    for the line `"GET /index.html HTTP/1.1"`, using `count_tokens`.

  Build with `gcc main.c scan.c -o scan`. The first check runs the whole program with
  `cy-run`, and the second links `scan.c` against a hidden test with `cy-test`, so
  `count_tokens` has to be right for other inputs too.
hints:
  - "`scan.c` should `#include \"scan.h\"` so the compiler checks the body against the declaration."
  - "Track whether you are inside a token, and count a new token each time you cross from whitespace into a non-space character."
folder: /home/learner/lab/program-structure-and-linkage/scanner
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/scanner
  [ -f /home/learner/lab/program-structure-and-linkage/scanner/main.c ] && exit 0
  cat > /home/learner/lab/program-structure-and-linkage/scanner/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("0 tokens\n");
      return 0;
  }
  C
checks:
  - name: the program counts the tokens in the line
    run: cy-run /home/learner/lab/program-structure-and-linkage/scanner
    expect: 3 tokens
  - name: count_tokens is correct for other inputs
    run: |
      cy-test /home/learner/lab/program-structure-and-linkage/scanner <<'C'
      #include <cy/assert.h>
      #include "scan.h"

      CY_TEST(counts) {
          CY_ASSERT_EQ(count_tokens(""), 0);
          CY_ASSERT_EQ(count_tokens("one"), 1);
          CY_ASSERT_EQ(count_tokens("  lots   of   space  "), 3);
          CY_ASSERT_EQ(count_tokens("a\tb\nc"), 3);
      }
      C
    expect: ok
solution: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/scanner
  cd /home/learner/lab/program-structure-and-linkage/scanner
  cat > scan.h <<'C'
  long count_tokens(const char *text);
  C
  cat > scan.c <<'C'
  #include "scan.h"

  long count_tokens(const char *text) {
      long tokens = 0;
      int in_token = 0;
      for (const char *p = text; *p; p++) {
          if (*p == ' ' || *p == '\n' || *p == '\t') {
              in_token = 0;
          } else if (!in_token) {
              in_token = 1;
              tokens++;
          }
      }
      return tokens;
  }
  C
  cat > main.c <<'C'
  #include <stdio.h>
  #include "scan.h"

  int main(void) {
      const char *line = "GET /index.html HTTP/1.1";
      printf("%ld tokens\n", count_tokens(line));
      return 0;
  }
  C
  gcc main.c scan.c -o scan
  ./scan
```

````mistakes
A unit can call only what it was told about. Leave `#include "scan.h"` out of `main.c`:

```c
#include <stdio.h>

int main(void) {
    const char *line = "GET /index.html HTTP/1.1";
    printf("%ld tokens\n", count_tokens(line));
    return 0;
}
```

The compiler meets `count_tokens` with no declaration in sight:

```console
$ gcc -std=c23 -Wall -Wextra main.c scan.c -o scan
main.c: In function 'main':
main.c:5:28: error: implicit declaration of function 'count_tokens' [-Wimplicit-function-declaration]
    5 |     printf("%ld tokens\n", count_tokens(line));
      |                            ^~~~~~~~~~~~
main.c:5:15: warning: format '%ld' expects argument of type 'long int', but argument 2 has type 'int' [-Wformat=]
    5 |     printf("%ld tokens\n", count_tokens(line));
      |             ~~^            ~~~~~~~~~~~~~~~~~~
      |               |            |
      |               long int     int
      |             %d
```

This is a compile error in the `main.c` unit, not a link error, and it names a line.
Calling an undeclared function was allowed before C99, with the function assumed to return
`int`. GCC still makes that assumption to keep checking the rest of the line, which is
why the next warning complains that `%ld` does not match an `int`. Clang treats the name
as unknown, as C23 does:

```console
$ clang -std=c23 -Wall -Wextra main.c scan.c -o scan
main.c:5:28: error: use of undeclared identifier 'count_tokens'
    5 |     printf("%ld tokens\n", count_tokens(line));
      |                            ^~~~~~~~~~~~
1 error generated.
```

Either way, the unit was never shown what `count_tokens` is. The fix is the include. Give
the unit the declaration, so it knows the shape of the call, and let the linker supply
the body from the other unit afterward.
````
