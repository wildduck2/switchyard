---
id: the-four-stages
title: The four stages
summary: "One `gcc` command hides four programs run in a row: the preprocessor, the compiler, the assembler and the linker. Stop after each with -E, -S and -c, and read what it produced."
minutes: 14
objectives:
  - Name the four stages a source file passes through to become a program
  - Stop the build after each stage with -E, -S and -c and read its output
  - Explain why a missing function is a link error, not a compile error
sources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC: Options Controlling the Kind of Output"
    url: https://gcc.gnu.org/onlinedocs/gcc/Overall-Options.html
resources:
  - title: "cppreference: Phases of translation"
    url: https://en.cppreference.com/w/c/language/translation_phases
    kind: reference
    note: The standard's own list of the steps that turn source text into a program.
---

In the first lesson, `gcc hello.c -o hello` turned your source into an executable
"with nothing in between at run time." That was true about run time, but the build
itself is not one step. `gcc` is a driver: it runs four programs in a row, hands each
one's output to the next, and deletes the files in between so you never see them. This
lesson runs those four programs by hand and reads what each one makes.

## Four programs in a row

A C source file becomes an executable in four **stages**, each a separate tool:

- The **preprocessor** handles the lines starting with `#` and does text substitution:
  it pastes in headers and expands macros. Its output is still C.
- The **compiler** turns that C into **assembly**, the processor's instructions
  written as text.
- The **assembler** turns the assembly into an **object file**: the same
  instructions as raw bytes, plus a list of the names it defines and the names it
  still needs.
- The **linker** joins the object files and the libraries into one executable,
  filling in every name one object borrowed from another.

`gcc` has a flag to stop after each of the first three, so you can look.

## The preprocessor: `-E`

Here is the program for this lesson. Put it in `stages.c`.

```c
#include <stdio.h>

#define GREETING "stage check"
#define LINES 3

int main(void) {
    for (int i = 1; i <= LINES; i++) {
        printf("%s %d\n", GREETING, i);
    }
    return 0;
}
```

`-E` runs only the preprocessor and prints the result. The output is long, because
`#include <stdio.h>` pastes in the whole header, so look at the last lines, your own
code after the preprocessor has touched it:

```console
$ gcc -E stages.c | tail -n 12




# 6 "stages.c"
int main(void) {
    for (int i = 1; i <= 3; i++) {
        printf("%s %d\n", "stage check", i);
    }
    return 0;
}
```

Both `#define` lines are gone, and every `LINES` became `3` and every `GREETING`
became `"stage check"`. A **macro** (a name the preprocessor replaces with its
definition) is pure text substitution, done before the compiler sees anything. The
`# 6 "stages.c"` is a line marker the preprocessor leaves so later stages can point
errors at the right line. The compiler never sees the word `LINES`.

## The compiler: `-S`

`-S` runs the preprocessor and the compiler, then stops, leaving the assembly in a
`.s` file. This is the stage that does the real translation, from C to machine
instructions written as text:

```console
$ gcc -S stages.c -o stages.s
$ head -40 stages.s
	.file	"stages.c"
	.text
	.section	.rodata
.LC0:
	.string	"stage check"
.LC1:
	.string	"%s %d\n"
	.text
	.globl	main
	.type	main, @function
main:
.LFB0:
	.cfi_startproc
	endbr64
	pushq	%rbp
	.cfi_def_cfa_offset 16
	.cfi_offset 6, -16
	movq	%rsp, %rbp
	.cfi_def_cfa_register 6
	subq	$16, %rsp
	movl	$1, -4(%rbp)
	jmp	.L2
.L3:
	movl	-4(%rbp), %eax
	leaq	.LC0(%rip), %rsi
	leaq	.LC1(%rip), %rcx
	movl	%eax, %edx
	movq	%rcx, %rdi
	movl	$0, %eax
	call	printf@PLT
	addl	$1, -4(%rbp)
.L2:
	cmpl	$3, -4(%rbp)
	jle	.L3
	movl	$0, %eax
	leave
	.cfi_def_cfa 7, 8
	ret
.LFE0:
```

You do not need to read assembly yet, but notice three things. The two strings sit in
a read-only section near the top. The loop is `cmpl $3, -4(%rbp)` and `jle .L3`: the
counter is compared with 3 and the code jumps back while it is less or equal, the `<=
LINES` from your source. And `call printf@PLT` is where `printf` runs, except there is
no `printf` here, only its name and a call to it. The compiler wrote everything it
could and left that name for later. A whole module later in the course reads this
output closely; for now, the point is that `-S` is where C turns into instructions.

## The assembler: `-c`

`-c` goes one stage further: it assembles the instructions into an object file, the
bytes themselves, but does not link. `file` names what came out:

```console
$ gcc -c stages.c -o stages.o
$ file stages.o
stages.o: ELF 64-bit LSB relocatable, x86-64, version 1 (SYSV), not stripped
```

**Relocatable** is the key word: it holds machine code, but not at fixed addresses
and not yet a program you can run. `nm` lists the names in an object file, and it
shows the hole the compiler left:

```console
$ nm stages.o
0000000000000000 T main
                 U printf
```

`T main` means this object *defines* `main` (T is the text, the code). `U printf`
means it *uses* `printf` but does not define it: an undefined name, with no address.
That U is the whole reason the next stage exists.

## The linker: joining the pieces

The linker takes the object file and the C standard library (where `printf` really
lives) and resolves every `U` into a real address. `gcc` with no stage flag runs it:

```console
$ gcc stages.o -o stages
$ ./stages
stage check 1
stage check 2
stage check 3
```

Now `printf`'s `U` points at the library's code, and `stages` is a complete
executable. The one command from the first lesson, `gcc stages.c -o stages`, does all
four stages at once and cleans up the `.i`, `.s` and `.o` files in between. Knowing
they are there is what lets you read an error: it tells you which of the four tools is
complaining.

```quiz
id: preprocessor-output
question: "After `#define LINES 3`, what does the compiler stage receive where your source wrote `i <= LINES`?"
options:
  - text: "`i <= 3`, because the preprocessor already replaced `LINES` with `3`."
    correct: true
    why: The preprocessor does text substitution first, so the compiler never sees the name `LINES`.
  - text: "`i <= LINES`, and the compiler looks up the macro itself."
    why: Macros are expanded by the preprocessor, before the compiler runs. `gcc -E` shows the result.
  - text: "`i <= 3.0`, since macros become floating-point constants."
    why: A macro is pure text substitution; `3` stays the text `3`.
  - text: Nothing; the loop is removed because `LINES` is a constant.
    why: The preprocessor substitutes text, it does not evaluate or remove loops.
explain: "`gcc -E` prints the preprocessed source, and there the line reads `for (int i = 1; i <= 3; i++)`."
```

```quiz
id: nm-undefined
question: "`nm stages.o` prints `T main` and `U printf`. Why is `printf` marked `U`?"
options:
  - text: This object uses `printf` but does not define it; the linker fills in its address later.
    correct: true
    why: U is an undefined symbol, a name the object borrows and the linker must resolve.
  - text: "`printf` is unused, so the compiler dropped it."
    why: U means undefined, not unused; the code calls `printf`, it just does not contain it.
  - text: "`printf` failed to compile."
    why: The object compiled fine; `printf` is simply defined elsewhere, in the standard library.
  - text: "`U` means the symbol is universal and needs no linking."
    why: U is undefined. Linking against the C library is exactly what resolves it.
explain: "`printf` lives in the C standard library. The compiler writes a call to its name and leaves a U; the linker joins the library and turns that U into a real address."
```

## Build it stage by stage

```task
id: stage-pipeline
title: Build with the macros doing the arithmetic
goal: |
  In `~/lab/getting-started/stages`, write `main.c` with two macros and print one
  line. Define `BOXES` as `7` and `PER_BOX` as `12` with `#define`, then print their
  product so the program prints exactly:

  ```
  84 items
  ```

  Let the macros do the multiplication in the `printf`, so the preprocessor and the
  compiler each do their part. Build it with `gcc main.c -o stages`. The check uses
  `cy-run`, which compiles `main.c` and runs it.
hints:
  - "`#define BOXES 7` on its own line, with no `=` and no semicolon."
  - "`printf(\"%d items\\n\", BOXES * PER_BOX);` prints the product; `%d` is one integer."
folder: /home/learner/lab/getting-started/stages
setup: |
  mkdir -p /home/learner/lab/getting-started/stages
checks:
  - name: the program prints the computed total
    run: cy-run /home/learner/lab/getting-started/stages
    expect: 84 items
solution: |
  mkdir -p /home/learner/lab/getting-started/stages
  cd /home/learner/lab/getting-started/stages
  cat > main.c <<'C'
  #include <stdio.h>

  #define BOXES 7
  #define PER_BOX 12

  int main(void) {
      printf("%d items\n", BOXES * PER_BOX);
      return 0;
  }
  C
  gcc main.c -o stages
  ./stages
```

````mistakes
The error you meet tells you which stage failed, so the stage names are worth knowing.

Call a function you declared but never wrote, and the first three stages pass: the
compiler is happy with a name it has been told about. The linker is the one that
cannot find it.

```console
$ gcc main.c -o prog
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/cchVTW8g.o: in function `main':
main.c:(.text+0xe): undefined reference to `deposit'
collect2: error: ld returned 1 exit status
```

`ld` is the linker and `undefined reference` is its voice: a `U` that no object or
library filled in. It is never a line-by-line message like the compiler's, because by
the time the linker runs, the lines are gone; it knows only names. When you see
`undefined reference`, the fix is a missing file to link or a missing definition, not
a typo on a line.
````
