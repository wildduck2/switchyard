---
id: the-toolchain
title: The toolchain
summary: Compile and run a C program with GCC and Clang, see what a compiler turns source into, and learn why the course uses both compilers.
minutes: 12
objectives:
  - Compile and run a program with gcc and with clang
  - Name what the compiler produces and read it with file
  - Explain why the course reads both compilers' output
sources:
  - title: "Modern C, 3rd edition: Getting started"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC: Invoking GCC"
    url: https://gcc.gnu.org/onlinedocs/gcc/Invoking-GCC.html
  - title: "Clang command line reference"
    url: https://clang.llvm.org/docs/ClangCommandLineReference.html
resources:
  - title: "Beej's Guide to C Programming: Hello, world"
    url: https://beej.us/guide/bgc/html/split/hello-world.html
    kind: guide
    note: A gentle walk through the first program and the compile command.
---

You already write code in some language. In most of them a single tool runs your
program: `python app.py`, `node app.js`. C is different. C source is **compiled**:
a program called the compiler turns your text into a file of machine instructions
the processor runs directly, with nothing in between at run time. That is why C is
fast, and why a mistake can crash the machine instead of raising an exception. This
first module is about the tool that does the translation, and how to read what it
tells you.

## Two compilers, one language

The course uses two C compilers: **GCC** (the GNU Compiler Collection) and **Clang**
(the compiler from the LLVM project). Both implement the same language, the 2024 C
standard, called **C23**. We use both because they do not say the same things: when
your code is wrong, their error messages differ, and reading both makes you better
at reading either. The sandbox has both installed.

```console
$ gcc --version
gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
$ clang --version
Ubuntu clang version 21.1.8 (6ubuntu1)
```

Those exact version numbers are what this course captured its output against. Your
sandbox has the same ones, so everything printed in these lessons is what you will
see.

## Your first program

Here is a complete C program. Put it in a file called `hello.c`.

```c
#include <stdio.h>

int main(void) {
    printf("hello from C\n");
    return 0;
}
```

Three things are worth naming now, and each gets a whole lesson later:

- `#include <stdio.h>` pulls in the declarations for the standard input/output
  library, which is where `printf` comes from.
- `int main(void)` is the function the program starts at. It returns an `int`, the
  program's exit status: `0` means success.
- `printf("hello from C\n")` prints its text. The `\n` is a newline.

## Compiling and running

Compile it with `gcc`, give the result a name with `-o`, and run it:

```console
$ gcc hello.c -o hello
$ ./hello
hello from C
```

`gcc hello.c -o hello` read your source and wrote a program called `hello`. The
`./` in `./hello` means "the file named hello in this directory"; without it the
shell would look only in the system's program directories.

If you leave off `-o`, GCC names the output `a.out`, a tradition older than you are:

```console
$ gcc hello.c
$ ./a.out
hello from C
```

Clang works the same way, with the same flags:

```console
$ clang hello.c -o hello-clang
$ ./hello-clang
hello from C
```

## What the compiler produced

The output is not text and not bytecode. It is a native executable. The `file`
command names what a file is:

```console
$ gcc hello.c -o hello
$ file hello
hello: ELF 64-bit LSB pie executable, x86-64
```

**ELF** is the file format Linux uses for programs and libraries; **x86-64** is the
processor's instruction set. There is no interpreter and no virtual machine in that
line: the file holds instructions your CPU runs. The next lesson takes the program
apart stage by stage to show how the text became this.

## The standard the compiler speaks

C has had several revisions over fifty years. This course is written for the newest,
C23. A program can ask which standard is in effect through the macro
`__STDC_VERSION__`, and the two compilers do not answer the same way by default:

```console
$ gcc -dM -E hello.c | grep __STDC_VERSION__
#define __STDC_VERSION__ 202311L
$ clang -dM -E hello.c | grep __STDC_VERSION__
#define __STDC_VERSION__ 201710L
```

`202311L` is C23's number (the year and month it was finalized); `201710L` is C17's.
GCC 15 already defaults to C23, but Clang 21 still defaults to C17, so a C23-only
feature such as `nullptr` is rejected by a bare `clang` until you ask for the newer
standard. That is why later lessons and the grading commands write `-std=c23` out
explicitly: it pins both compilers to the same language instead of trusting a default.

```quiz
id: what-compiler-produces
question: After `gcc hello.c -o hello` succeeds, what is the file `hello`?
options:
  - text: A native executable of machine instructions the CPU runs directly.
    correct: true
    why: The compiler translated the source to machine code in an ELF executable; file confirms it.
  - text: A text file of C source the computer reads each time it runs.
    why: The source was the input. The output is compiled machine code, not text.
  - text: Bytecode for a virtual machine, like Java's class files.
    why: C compiles to native machine code; there is no virtual machine between the program and the CPU.
  - text: A shell script that runs the program.
    why: It is an ELF executable, as the file command shows, not a script.
explain: C is compiled to native code. `gcc hello.c -o hello` wrote an ELF x86-64 executable that the processor runs with nothing in between.
```

```quiz
id: why-two-compilers
question: Why does this course use both GCC and Clang?
options:
  - text: They implement the same language but word their diagnostics differently, so reading both sharpens your eye.
    correct: true
    why: Both are C23 compilers; their error messages differ, and that difference is worth learning from.
  - text: GCC compiles the language and Clang only checks style.
    why: Both are full compilers for the same language.
  - text: A program must be compiled by both to run.
    why: Either one alone produces a working program; the course uses both to compare their output.
  - text: Clang runs on Linux and GCC does not.
    why: Both run on Linux and are installed in the sandbox.
explain: GCC and Clang are two complete C23 compilers. Their diagnostics are worded differently, and seeing both makes you better at reading either.
```

## Build and run it yourself

The sandbox has `gcc`, `clang`, and the course's grading helpers. One of them,
`cy-run`, builds the C files in a folder and prints only what the program writes, so
you can check a program's output without seeing the compiler's messages.

```task
id: first-program
title: Compile and run your own program
goal: |
  In `~/lab/getting-started/hello`, write `main.c` so the program prints exactly:

  ```
  hello from C
  ```

  Then build and run it with `gcc main.c -o hello` and `./hello`. The check uses
  `cy-run`, which compiles `main.c` and runs it.
hints:
  - "`printf` from `<stdio.h>` prints text; end the line with `\\n`."
  - "`main` returns `int`; `return 0;` means success."
folder: /home/learner/lab/getting-started/hello
setup: |
  mkdir -p /home/learner/lab/getting-started/hello
checks:
  - name: the program prints the greeting
    run: cy-run /home/learner/lab/getting-started/hello
    expect: hello from C
solution: |
  mkdir -p /home/learner/lab/getting-started/hello
  cd /home/learner/lab/getting-started/hello
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("hello from C\n");
      return 0;
  }
  C
  gcc main.c -o hello
  ./hello
```

````mistakes
Two mistakes are so common they are worth meeting now.

Forgetting the `./` and running `hello`:

```console
$ hello
zsh: command not found: hello
```

The shell looks for programs on its path, not in the current directory, so you name
the directory with `./`.

Leaving off a semicolon. C needs one after most statements, and the compiler points
at where it noticed the lack, which is the *next* line, not the one you forgot it on:

```console
$ gcc bad.c
bad.c: In function 'main':
bad.c:2:31: error: expected ';' before 'return'
    2 | int main(void){ printf("hi\n") return 0; }
      |                               ^~~~~~~
```

Clang words the same mistake differently, and even shows you where the semicolon
belongs:

```console
$ clang bad.c
bad.c:2:31: error: expected ';' after expression
    2 | int main(void){ printf("hi\n") return 0; }
      |                               ^
      |                               ;
1 error generated.
```

Reading that second kind of message, closely, is the skill the rest of this module
builds.
````
