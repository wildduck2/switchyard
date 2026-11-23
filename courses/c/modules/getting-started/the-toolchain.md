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

You already write code in some language. In many of them one tool runs your program
from its source, as in `python app.py` or `node app.js`. C works differently. A
program called the *compiler* first translates your source into a file of machine
instructions, and the processor then runs that file directly, with nothing in between.
That is a large part of why C programs are fast. It is also why a mistake can crash
the program outright, where another language would raise an exception. This first
module is about the compiler: how to run it, and how to read what it tells you.

## Two compilers, one language

The course uses two C compilers, GCC (the GNU Compiler Collection) and Clang (the
compiler from the LLVM project). Both implement the same language, the 2024 C standard,
known as C23. When your code is wrong, the two describe the problem in different words,
and reading both makes you better at reading either. The sandbox has both installed.

```console
$ gcc --version | head -n 1
gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0
$ clang --version | head -n 1
Ubuntu clang version 21.1.8 (6ubuntu1)
```

`--version` prints a few more lines, the copyright notice and where the compiler is
installed, and `head -n 1` keeps only the first, which names the version. The course
captured its output with these exact versions, and your sandbox has the same ones, so
the compilers' messages match the lessons. A few details depend on your machine's
processor instead, and the lessons point them out where they appear.

## Your first program

Here is a complete C program. Put it in a file called `hello.c`.

```c
#include <stdio.h>

int main(void) {
    printf("hello from C\n");
    return 0;
}
```

Three parts of it matter now, and each gets a lesson of its own later.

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

`gcc hello.c -o hello` read your source and wrote a program called `hello`. The `./`
in `./hello` means "the file named hello in this directory". Without it, the shell
would look for the program only in the directories on its path, where installed
programs live.

If you leave off `-o`, GCC names the output `a.out`, a default that goes back to the
first Unix systems:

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

The output is a native executable, not text or bytecode. The `file` command reports
what kind of file something is:

```console
$ gcc hello.c -o hello
$ file hello
hello: ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV), dynamically linked, interpreter /lib64/ld-linux-x86-64.so.2, BuildID[sha1]=3ce7e6d4b5b6f45fe7b309a5501b6aee2403110d, for GNU/Linux 3.2.0, not stripped
```

Read the line from the left. ELF is the file format Linux uses for programs and
libraries, and 64-bit LSB means 64-bit values stored with the least significant byte
first. A pie executable is a program that can be loaded at any address. x86-64 is the
processor's instruction set, and the course's output was captured on an x86-64
machine. On an Arm machine, such as a Mac with Apple silicon, the sandbox runs Arm
Linux and this part says `ARM aarch64` instead.

The rest of the line says how the program starts. Dynamically linked means it uses the
C library from the system at run time, and the interpreter is the program that loads
that library before `main` runs. The BuildID is a fingerprint that changes with every
build. `for GNU/Linux 3.2.0` is the oldest kernel the C library supports, and not
stripped means the file still holds the names of its functions. Nothing in the line
mentions a virtual machine, because the file holds instructions your CPU runs itself.
The next lesson takes the build apart stage by stage to show how the text became this
file.

## The standard the compiler speaks

C has been revised several times in its fifty years, and this course is written for
the newest revision, C23. A program can ask which standard is in effect through the
macro `__STDC_VERSION__`, and by default the two compilers give different answers.
`-E` stops the compiler after the preprocessor, which the next lesson covers, and `-dM`
makes it print every macro it has defined instead of the program:

```console
$ gcc -dM -E hello.c | grep __STDC_VERSION__
#define __STDC_VERSION__ 202311L
$ clang -dM -E hello.c | grep __STDC_VERSION__
#define __STDC_VERSION__ 201710L
```

`202311L` is C23's value, built from a year and a month, and `201710L` is C17's. GCC
15 already defaults to C23, while Clang 21 still defaults to C17. So a bare `clang`
rejects a C23 feature such as `nullptr`, with `use of undeclared identifier
'nullptr'`, until you ask for the newer standard. That is why later lessons and the
grading commands write `-std=c23` on every build. It puts both compilers on the same
language, whatever their defaults.

```quiz
id: what-compiler-produces
question: After `gcc hello.c -o hello` succeeds, what is the file `hello`?
options:
  - text: A native executable of machine instructions the CPU runs directly.
    correct: true
    why: The compiler translated the source to machine code in an ELF executable, and file confirms it.
  - text: A text file of C source the computer reads each time it runs.
    why: The source was the input. The output is compiled machine code, not text.
  - text: Bytecode for a virtual machine, like Java's class files.
    why: C compiles to native machine code, with no virtual machine between the program and the CPU.
  - text: A shell script that runs the program.
    why: It is an ELF executable, as the file command shows, not a script.
explain: C is compiled to native code. `gcc hello.c -o hello` wrote an ELF executable that the processor runs with nothing in between.
```

```quiz
id: why-two-compilers
question: Why does this course use both GCC and Clang?
options:
  - text: They implement the same language but word their diagnostics differently, so reading both sharpens your eye.
    correct: true
    why: Both are C23 compilers. Their error messages differ, and the difference is worth learning from.
  - text: GCC compiles the language and Clang only checks style.
    why: Both are full compilers for the same language.
  - text: A program must be compiled by both to run.
    why: Either one alone produces a working program. The course uses both to compare their output.
  - text: Clang runs on Linux and GCC does not.
    why: Both run on Linux and are installed in the sandbox.
explain: GCC and Clang are two complete C23 compilers. Their diagnostics are worded differently, and seeing both makes you better at reading either.
```

## Build and run it yourself

The sandbox has `gcc`, `clang` and the course's grading helpers. One of them,
`cy-run`, builds the C files in a folder and prints only what the program writes, so a
check can compare a program's output without the compiler's messages in the way.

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
  - "`printf` from `<stdio.h>` prints text. End the line with `\\n`."
  - "`main` returns `int`, and `return 0;` means success."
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
Two mistakes are common enough to meet now. The first is forgetting the `./` and
running `hello`:

```console
$ hello
zsh: command not found: hello
```

The shell looks for programs on its path, not in the current directory, so you name
the directory with `./`.

The second is leaving off a semicolon. C needs one after most statements. GCC reports
the place where the semicolon belongs, names the token it found there instead,
`return`, and prints the missing `;` under the gap:

```console
$ gcc bad.c
bad.c: In function 'main':
bad.c:2:31: error: expected ';' before 'return'
    2 | int main(void){ printf("hi\n") return 0; }
      |                               ^~~~~~~
      |                               ;
```

In the sandbox's terminal GCC prints names in curly quotes, as in `‘main’`, because the
terminal uses a UTF-8 locale. The lessons show them in plain quotes, and the meaning
is the same. Clang describes the same mistake in other words, and also prints the
missing `;`:

```console
$ clang bad.c
bad.c:2:31: error: expected ';' after expression
    2 | int main(void){ printf("hi\n") return 0; }
      |                               ^
      |                               ;
1 error generated.
```

Reading messages like these closely is the skill the rest of this module builds.
````
