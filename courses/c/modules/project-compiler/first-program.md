---
id: first-program
title: "The simplest program"
summary: "Start a compiler for a C subset that writes x86-64 assembly, and make it turn a program that returns a constant into something the system tools can assemble, link and run."
minutes: 25
objectives:
  - Name the stages between C source and a running program, and which ones this compiler owns
  - Read the tree a parser builds for a return statement and walk it to emit assembly
  - Assemble and link the compiler's output with the system gcc and read the exit status
sources:
  - title: "Nora Sandler: Writing a C Compiler"
    url: https://norasandler.com/2017/11/29/Write-a-Compiler.html
  - title: "System V AMD64 ABI"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "GNU as: assembler directives"
    url: https://sourceware.org/binutils/docs/as/Pseudo-Ops.html
  - title: "cppreference: main function"
    url: https://en.cppreference.com/w/c/language/main_function
resources:
  - title: "chibicc: a small C compiler"
    url: https://github.com/rui314/chibicc
    kind: tool
    note: The project whose commit history this course follows; read it after finishing, it will look familiar.
  - title: "Computer Systems: A Programmer's Perspective"
    url: https://csapp.cs.cmu.edu/
    kind: book
    note: Chapter 3 is the longer version of the x86-64 you already know.
---

You have spent the course so far feeding programs to `gcc`. This module turns the tool around:
you will write the compiler. By the last lesson you will have a program of about fifteen hundred
lines of C that reads a C file, writes *x86-64 assembly*, and is good enough to compile itself.

That sounds like a lot, and it is, which is why it is built in ten small steps that each end with
a program that runs. This lesson is the first step, the smallest one that is still a compiler: it
takes `int main() { return 42; }` and produces a program whose exit status is 42.

## What the compiler owns

A C compiler is a pipeline. The part you write turns text into assembly; the system's tools do
the rest, exactly as they do when you run `gcc`:

```text
  main.c        lex         parse         gen          as          ld
 ---------> tokens ---> a tree ---> assembly ---> object ---> program
  source      lex.c      parse.c      gen.c       (system)    (system)
              \________ your compiler ________/
```

The assembler `as` turns assembly text into an object file and the linker `ld` joins objects into
an executable, and `gcc prog.s -o prog` runs both for you. Those are the same tools you met in the
linkers module, and you will keep using them. Not writing an assembler and a linker is what keeps
this project small enough to finish.

The compiler emits x86-64 assembly, so the lab assembles and links it with the x86-64 toolchain,
`x86_64-linux-gnu-gcc`, and runs the result with `cy-x86`. On an x86-64 machine those are the
native tools; on any other host, including this Arm sandbox, they are the cross compiler and an
emulator, and the commands read the same. The assembly module introduced both.

The first two stages, the *lexer* and the *parser*, are the technique from the parsing
module, so this project hands them to you and grows them lesson by lesson. In every lesson you
write one new piece in a file of its own, and the rest of the compiler, correct and tested, is
already in place. Here the piece is `gen.c`, the *code generator*.

## The program you work in

Every task in this module uses one folder, `~/lab/project-compiler/cc`. Its files, as they stand
now:

```text
cc.h      the types shared by every file: Token, Node, Function, Program
main.c    reads the source file, runs the three stages, reports errors
lex.c     source text -> a linked list of tokens
parse.c   tokens -> a tree
gen.c     the tree -> assembly on standard output     <- you write this one
cc-run.sh compile one test with ./prog, assemble it for x86-64, run it under cy-x86, print the status
tests/    small C programs, each starting with "// exit: N"
```

The compiler is a plain program: `./prog file.c` reads one C file and prints assembly on
standard output. Nothing else is needed to use it: no flags, no output file.

## The tree for a return

The parser turns `return 42;` into a few nodes. `cc.h` defines them: a `Node` has a `kind`, a
left and right child, a number for literals, and a `next` pointer that links the statements of a
block into a list.

```c
struct Node {
    int kind;
    struct Node *next;
    struct Node *lhs;
    struct Node *rhs;
    long val;
    struct Node *body;
};

struct Function {
    struct Function *next;
    char *name;
    struct Node *body;
};

struct Program {
    struct Function *funcs;
};
```

For `int main() { return 42; }` the parser builds this:

```text
  Program
    funcs ---> Function "main"
                 body ---> BLOCK
                             body ---> RETURN
                                         lhs ---> NUM 42
```

A block is a list of statements; a return has one child, the value it returns. The code generator
walks this tree and prints one or two instructions for each node. There is no clever step in
between: the tree already has the shape of the output.

## The code generator

For that tree the generator below prints the assembly. It is the whole of `gen.c`:

```c
#include "cc.h"

void gen_expr(struct Node *n) {
    if (n->kind == ND_NUM) {
        printf("  mov $%ld, %%rax\n", n->val);
        return;
    }
}

void gen_stmt(struct Node *n) {
    if (n->kind == ND_RETURN) {
        if (n->lhs)
            gen_expr(n->lhs);
        printf("  ret\n");
        return;
    }
    if (n->kind == ND_BLOCK) {
        struct Node *s = n->body;
        while (s) {
            gen_stmt(s);
            s = s->next;
        }
        return;
    }
    error("this statement is not supported yet");
}

void gen_function(struct Function *fn) {
    printf("  .globl %s\n", fn->name);
    printf("  .text\n");
    printf("%s:\n", fn->name);
    gen_stmt(fn->body);
}

void gen_program(struct Program *prog) {
    struct Function *fn = prog->funcs;
    while (fn) {
        if (fn->body)
            gen_function(fn);
        fn = fn->next;
    }
    printf("  .section .note.GNU-stack,\"\",@progbits\n");
}
```

Read it from the bottom up. `gen_program` prints a function's
header for every function with a body, and ends the file with a line about the stack that is
explained below. `gen_function` prints `.globl main`, which makes the name visible to the
linker, `.text`, which says the next lines are code, and the label `main:`. `gen_stmt` walks a
block's list of statements and, for a `return`, evaluates its value and prints `ret`. `gen_expr`
handles the only expression there is, a number, by moving it into `%rax`.

Why `%rax`? Because the System V calling convention, which you know from the assembly module,
returns an integer in `rax`, and the C runtime starts a program by calling `main` and passing its
return value to the `exit` system call. That is all an *exit status* is.

## Running it

Here is the compiler at work on `tests/s1-ret42.c`, whose first line is a comment the test suite
will read much later, `// exit: 42`:

```console
$ cat tests/s1-ret42.c
// exit: 42
int main() { return 42; }
```

The generated assembly, which is what the compiler printed:

```console
$ ./prog tests/s1-ret42.c
  .globl main
  .text
main:
  mov $42, %rax
  ret
  .section .note.GNU-stack,"",@progbits
```

Next, assemble and link it with `gcc` and run the result. A program's exit status is not printed;
the shell keeps it in `$?`:

```console
$ ./prog tests/s1-ret42.c > ret42.s && x86_64-linux-gnu-gcc ret42.s -o ret42 && cy-x86 ./ret42; echo $?
42
```

The `42` is the status. Your compiler's output, assembled and linked for x86-64, run under
`cy-x86`, returned what the C source said.

## Compare with the real thing

Ask gcc for the assembly of the same file. At `-O1`, with the bookkeeping directives filtered
out, it prints the same two instructions in a different spelling:

```console
$ x86_64-linux-gnu-gcc -S -O1 -fno-asynchronous-unwind-tables -fcf-protection=none -o - tests/s1-ret42.c | grep -v "^\s*\."
main:
	movl	$42, %eax
	ret
```

`movl $42, %eax` writes the 32-bit register, which zero-extends into `rax`. Yours writes all of
`%rax` with `mov $42, %rax`, which the assembler reads as `movq`. Both leave 42 where the
caller looks. gcc's `-O0` output, which is what a compiler without an optimizer should be
compared with, also sets up a frame. This one will get a frame two lessons from now, when there
are variables to put in it.

The assembler's own view of your file, to check that the two lines became real instructions:

```console
$ x86_64-linux-gnu-as ret42.s -o ret42.o && x86_64-linux-gnu-objdump -d ret42.o | tail -6

Disassembly of section .text:

0000000000000000 <main>:
   0:	48 c7 c0 2a 00 00 00 	mov    $0x2a,%rax
   7:	c3                   	ret
```

`48 c7 c0 2a 00 00 00` is `mov $0x2a, %rax` in machine code, and `c3` is `ret`. A compiler is
nothing more than the thing that decides which of these bytes a line of C becomes.

## The line about the stack

The last line of the output is not code:

```text
  .section .note.GNU-stack,"",@progbits
```

It is an empty section with a special name. Its presence tells the linker that this file does not
need an executable stack, and gcc writes it into every file it compiles. On this toolchain the
linker's default is a non-executable stack anyway:

```console
$ readelf -lW ret42 | grep GNU_STACK; readelf -lW nonote | grep GNU_STACK
  GNU_STACK      0x000000 0x0000000000000000 0x0000000000000000 0x000000 0x000000 RW  0x10
  GNU_STACK      0x000000 0x0000000000000000 0x0000000000000000 0x000000 0x000000 RW  0x10
```

Both programs, with and without the line, link as `RW`, not `RWE`. The line still goes in:
older linkers read the absence of it as "this code might need an executable stack", and a program
with an executable stack is easier to attack. Emit it, as gcc does.

```quiz
id: first-exit-status
question: "The assembly is `main:` then `mov $7, %rax` then `ret`. What is the program's exit status?"
options:
  - text: "7"
    correct: true
    why: "`main` returns its value in rax, the C runtime passes it to exit, and the shell reports it in $?."
  - text: "0, because exit statuses always start at zero"
    why: "Nothing resets rax before the return, and the 7 is still there when the runtime reads it."
  - text: "The program does not link, because there is no call to exit"
    why: "The C runtime that calls main also calls exit with main's result, so main only has to return."
  - text: "It is undefined, because no frame was set up"
    why: "A function that never touches the stack needs no frame, and ret simply pops the return address."
explain: "The convention is that an integer result travels in rax, and the runtime that called main turns it into the exit status. The shell shows it in $?."
```

```quiz
id: first-which-stage
question: "Which stage of the pipeline turns the text `mov $42, %rax` into the bytes `48 c7 c0 2a 00 00 00`?"
options:
  - The lexer in `lex.c`
  - The code generator in `gen.c`
  - text: "The assembler, `as`"
    correct: true
    why: "The compiler prints assembly as text. `as` encodes each instruction as machine code in an object file."
  - The linker, `ld`
explain: "The compiler you write ends at assembly text. The assembler encodes it and the linker joins the objects into a program."
```

```quiz
id: first-trace
question: "For `int main() { return 3; }` the tree is a BLOCK holding a RETURN whose child is NUM 3. In which order does your generator print things?"
shuffle: false
options:
  - "`ret`, then `mov $3, %rax`, then `main:`"
  - text: "`.globl main`, `main:`, then `mov $3, %rax`, then `ret`"
    correct: true
    why: "The function header comes first, then the return statement evaluates its child and returns."
  - "`mov $3, %rax`, then `.globl main`, then `ret`"
  - "`main:`, then `ret`, then `mov $3, %rax`"
explain: "A return evaluates its value into rax first and only then returns, so the expression's instruction comes before ret."
```

## Write the code generator

```task
id: emit-return
title: Emit assembly for a returned constant
goal: |
  In `~/lab/project-compiler/cc`, the lexer, the parser and `main.c` are written and `gen.c` is a
  stub that prints nothing. Write `gen.c` so the compiler turns `int main() { return N; }` into a
  program with exit status N:

  - `gen_program` emits every function that has a body, then ends the output with the line
    `  .section .note.GNU-stack,"",@progbits`;
  - a function is `.globl name`, `.text`, then the label `name:`, then its body;
  - a block runs its statements in order, and a `return` evaluates its value into `%rax` and
    then prints `ret`;
  - a number is `mov $N, %rax`, with N read from the node's `val`.

  Build with `cy-build .`, then run a program with `sh cc-run.sh tests/s1-ret42.c`, which
  compiles it with `./prog`, assembles and links it with `gcc`, runs it and prints `exit=` and the
  status.
hints:
  - "`n->val` is a `long`, so print it with `%ld`. In a `printf` format a literal `%` is written `%%`, so `%rax` is `%%rax`."
  - "`n->body` is the first statement of a block and `s->next` is the next one, until it is a null pointer."
  - "A function's body is a node too, so `gen_function` can hand `fn->body` to `gen_stmt`."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/first-program.sh
  prepare_first_program
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: return 42 gives exit status 42
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s1-ret42.c
    expect: exit=42
  - name: return 0 and return 255 work too
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s1-ret0.c && sh cc-run.sh tests/s1-ret255.c
    expect: "exit=0\nexit=255"
  - name: The output ends by marking the stack non-executable
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && ./prog tests/s1-ret42.c | tail -n 1
    expect: .section .note.GNU-stack,"",@progbits
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > gen.c <<'C'
  #include "cc.h"

  void gen_expr(struct Node *n) {
      if (n->kind == ND_NUM) {
          printf("  mov $%ld, %%rax\n", n->val);
          return;
      }
  }

  void gen_stmt(struct Node *n) {
      if (n->kind == ND_RETURN) {
          if (n->lhs)
              gen_expr(n->lhs);
          printf("  ret\n");
          return;
      }
      if (n->kind == ND_BLOCK) {
          struct Node *s = n->body;
          while (s) {
              gen_stmt(s);
              s = s->next;
          }
          return;
      }
      error("this statement is not supported yet");
  }

  void gen_function(struct Function *fn) {
      printf("  .globl %s\n", fn->name);
      printf("  .text\n");
      printf("%s:\n", fn->name);
      gen_stmt(fn->body);
  }

  void gen_program(struct Program *prog) {
      struct Function *fn = prog->funcs;
      while (fn) {
          if (fn->body)
              gen_function(fn);
          fn = fn->next;
      }
      printf("  .section .note.GNU-stack,\"\",@progbits\n");
  }
  C
  cy-build .
  sh cc-run.sh tests/s1-ret42.c
```

## When it goes wrong

````mistakes
A file without a `main`. The compiler happily turns any function into assembly, but a
program needs a `main` for the C runtime to call. Compile a file that only defines `answer` and
the failure is the linker's, not yours:

```console
$ printf 'int answer() { return 42; }\n' > nomain.c && ./prog nomain.c > nomain.s && x86_64-linux-gnu-gcc nomain.s -o nomain
/usr/bin/x86_64-linux-gnu-ld.bfd: /usr/lib/gcc-cross/x86_64-linux-gnu/15/../../../../x86_64-linux-gnu/lib/../lib/Scrt1.o: in function `_start':
(.text+0x1b): undefined reference to `main'
collect2: error: ld returned 1 exit status
```

`_start` is the runtime's entry point, in `Scrt1.o`, and it calls `main`. The message names the
symbol the linker could not find. Read linker errors from the end: the last name in quotes is
the one that is missing.

A syntax error in the C source. The parser stops at the first thing it did not expect and
the compiler exits with status 1, printing the line and the token it found:

```console
$ ./prog bad.c; echo status=$?; ./prog tests/nope.c; echo status=$?
cc: line 1: expected ';' but found '}'
status=1
cc: cannot open the input file
status=1
```

Both messages go to standard error, so they never end up in your assembly file. That is why the
compiler uses `dprintf(2, ...)` for errors: a half-written `out.s` is the usual symptom of a
compiler that reports an error on standard output.
````
