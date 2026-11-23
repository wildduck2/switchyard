---
id: many-files
title: A program in several files
summary: "Split a program into a header that declares and source files that define. Compile each to an object file and link them, or do it in one command, and see why a header has no code in it."
minutes: 15
objectives:
  - Split a program into a header and two source files
  - Compile each source separately and link the objects, or build all at once
  - Explain what belongs in a header and what belongs in a .c file
sources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC: Options for Linking"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
resources:
  - title: "cppreference: Source file inclusion"
    url: https://en.cppreference.com/w/c/preprocessor/include
    kind: reference
    note: What `#include "file.h"` does and how it differs from the angle-bracket form.
---

One file is fine for one idea, but a real program is many files, each holding a piece
you can read, test and reuse on its own. C divides each piece in two. A *header* says
what the piece offers, and a *source file* says how it does it. Other files include the
header to use the piece, and the linker joins the definitions at the end, the last of
the four stages from two lessons ago. This lesson builds a program from two source
files and a header, first by hand and then in one command.

## Declare in a header, define in a source

A *declaration* tells the compiler that a name exists and what its type is. A
*definition* provides the body. A header holds declarations, so any file can include it
and know how to call the functions. The example is a small library for the geometry of
a rectangle. Its header, `rect.h`, declares two functions and nothing more:

```c
int rect_area(int width, int height);
int rect_perimeter(int width, int height);
```

Each line is a *function prototype*. It gives the return type, the name and the
parameter types, and it ends in a semicolon where a body would go. It promises that
these functions exist somewhere. The definitions go in `rect.c`:

```c
#include "rect.h"

int rect_area(int width, int height) {
    return width * height;
}

int rect_perimeter(int width, int height) {
    return 2 * (width + height);
}
```

`#include "rect.h"` uses quotes instead of angle brackets. With quotes, the
preprocessor looks for the header next to the source file first, and only then in the
system's directories. `rect.c` includes its own header so that the compiler checks each
definition against its prototype. Finally, `main.c` uses the library by including the
same header:

```c
#include <stdio.h>
#include "rect.h"

int main(void) {
    printf("area %d\n", rect_area(4, 3));
    printf("perimeter %d\n", rect_perimeter(4, 3));
    return 0;
}
```

`main.c` never sees the bodies in `rect.c`. It has the prototypes from `rect.h`, which
is all the compiler needs to check the calls. The linker joins the bodies in later.

## Building it, stage by stage

Compile each source to an object file with `-c`, then link the objects together:

```console
$ gcc -c main.c
$ gcc -c rect.c
$ ls *.o
main.o	rect.o
$ gcc main.o rect.o -o rect
$ ./rect
area 12
perimeter 14
```

Each `gcc -c` stops at an object file, as in the stages lesson. `main.o` has a `U` for
`rect_area` and `rect_perimeter`, and `rect.o` defines them. The final
`gcc main.o rect.o` runs only the linker, which matches each `U` in `main.o` to the
definition in `rect.o`. Large projects compile each file separately so that they do not
rebuild everything when one file changes, and [[build-systems]] builds on that.

For a small program you can skip the object files and let `gcc` do every stage for
every file at once:

```console
$ gcc main.c rect.c -o rect
$ ./rect
area 12
perimeter 14
```

The result is the same. Every source file that holds a definition you use has to be in
the build. Leave one out and the linker tells you which name it could not find.

```quiz
id: header-contents
question: Why does `main.c` compile even though the bodies of `rect_area` and `rect_perimeter` are in another file?
options:
  - text: "`rect.h` gives it the prototypes, which is all the compiler needs to check the calls. The linker supplies the bodies later."
    correct: true
    why: A prototype is enough to compile a call. Definitions are joined at link time.
  - text: The compiler reads `rect.c` automatically when it sees the calls.
    why: It does not. `main.c` knows the functions only through the header it includes.
  - text: The functions are built into the compiler.
    why: They are your functions, declared in your header and defined in your `rect.c`.
  - text: "`#include \"rect.h\"` pastes in the bodies from `rect.c`."
    why: It pastes in `rect.h`, which has only declarations, not `rect.c`.
explain: "Compiling needs declarations, and linking needs definitions. The header carries the first, and the source file the second."
```

```quiz
id: forgot-source
question: You build with `gcc main.c -o rect` and leave out `rect.c`. What happens?
options:
  - text: The linker fails with `undefined reference to 'rect_area'`, because no object defines it.
    correct: true
    why: "`main.c` compiles against the prototypes, but with `rect.c` left out, nothing defines the bodies to link."
  - text: It builds, and the functions return 0.
    why: C does not supply empty bodies. A missing definition is a link error.
  - text: The compiler reports an error on the line that calls `rect_area`.
    why: Compiling succeeds. The failure comes from the linker, which names the symbol instead of a line.
  - text: It builds, with a warning that the file is incomplete.
    why: It is a hard linker error, not a warning.
explain: "Every definition you use must be in the build. The linker's `undefined reference` is the reminder, and it names what is missing."
```

## Build your own library

```task
id: split-rect
title: Split a program across a header and two sources
goal: |
  In `~/lab/getting-started/rectangle`, build the three-file program from this lesson:

  - `rect.h` declares `int rect_area(int width, int height);` and
    `int rect_perimeter(int width, int height);`
  - `rect.c` defines both: area is `width * height`, perimeter is `2 * (width + height)`.
  - `main.c` includes `<stdio.h>` and `"rect.h"`, and prints exactly:

    ```
    area 12
    perimeter 14
    ```

    using `rect_area(4, 3)` and `rect_perimeter(4, 3)`.

  Build with `gcc main.c rect.c -o rect`. The first check runs the whole program with
  `cy-run`. The second links `rect.c` against a hidden test with `cy-test`, so your
  functions have to be correct for other inputs, not only 4 by 3.
hints:
  - "`rect.c` should `#include \"rect.h\"` so the compiler checks the bodies against the prototypes."
  - "A header holds declarations only. [[the-preprocessor]] shows how to guard a header so it is safe to include twice. Here each file includes `rect.h` once, so it needs no guard yet."
folder: /home/learner/lab/getting-started/rectangle
setup: |
  mkdir -p /home/learner/lab/getting-started/rectangle
checks:
  - name: the program prints the area and perimeter
    run: cy-run /home/learner/lab/getting-started/rectangle
    expect: |-
      area 12
      perimeter 14
  - name: the functions are correct for other sizes
    run: |
      cy-test /home/learner/lab/getting-started/rectangle <<'C'
      #include <cy/assert.h>
      #include "rect.h"

      CY_TEST(areas) {
          CY_ASSERT_EQ(rect_area(4, 3), 12);
          CY_ASSERT_EQ(rect_area(5, 5), 25);
          CY_ASSERT_EQ(rect_area(1, 9), 9);
      }
      CY_TEST(perimeters) {
          CY_ASSERT_EQ(rect_perimeter(4, 3), 14);
          CY_ASSERT_EQ(rect_perimeter(2, 2), 8);
          CY_ASSERT_EQ(rect_perimeter(10, 1), 22);
      }
      C
    expect: ok
solution: |
  mkdir -p /home/learner/lab/getting-started/rectangle
  cd /home/learner/lab/getting-started/rectangle
  cat > rect.h <<'C'
  int rect_area(int width, int height);
  int rect_perimeter(int width, int height);
  C
  cat > rect.c <<'C'
  #include "rect.h"

  int rect_area(int width, int height) {
      return width * height;
  }

  int rect_perimeter(int width, int height) {
      return 2 * (width + height);
  }
  C
  cat > main.c <<'C'
  #include <stdio.h>
  #include "rect.h"

  int main(void) {
      printf("area %d\n", rect_area(4, 3));
      printf("perimeter %d\n", rect_perimeter(4, 3));
      return 0;
  }
  C
  gcc main.c rect.c -o rect
  ./rect
```

````mistakes
The most common first mistake with several files is building only the one with `main`:

```console
$ gcc main.c -o rect
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccDmLX8g.o: in function `main':
main.c:(.text+0x13): undefined reference to `rect_area'
/usr/bin/x86_64-linux-gnu-ld.bfd: main.c:(.text+0x3a): undefined reference to `rect_perimeter'
collect2: error: ld returned 1 exit status
```

`main.c` compiled, because the prototypes in `rect.h` satisfied the compiler. Then the
linker looked for the two bodies and found neither, because `rect.c` was never in the
build. The fix is to name every source file, as in `gcc main.c rect.c -o rect`, or to
compile `rect.c` to an object file and link it in. An `undefined reference` to your
own function almost always means a file you forgot to compile.
````
