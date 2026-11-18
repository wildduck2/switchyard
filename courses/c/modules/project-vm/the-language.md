---
id: the-language
title: "The language"
summary: "Define Quill, a small dynamically-typed language, write down its grammar, and start the C project that will run it by reading a program into memory."
minutes: 20
objectives:
  - "Describe Quill's values, statements and expressions from its grammar"
  - "Lay out a C project as a library of small pieces plus a thin main.c"
  - "Read a whole program from a stream into a growing heap buffer and count its lines"
sources:
  - title: "Crafting Interpreters: A Virtual Machine"
    url: https://craftinginterpreters.com/a-virtual-machine.html
  - title: "Crafting Interpreters: The Lox Language"
    url: https://craftinginterpreters.com/the-lox-language.html
  - title: "fread(3)"
    url: https://man7.org/linux/man-pages/man3/fread.3.html
resources:
  - title: "Crafting Interpreters (clox)"
    url: https://craftinginterpreters.com/contents.html
    kind: book
    note: "The book this module follows. Part III builds the same machine in more words."
---

For ten lessons you will build one program: a **bytecode virtual machine** for a small
language, written from scratch in C. By the end it will have functions, closures, strings
and a garbage collector, and it will run a recursive Fibonacci faster than a tree-walking
interpreter could. The parsing module taught you to turn text into a tree. This project
takes a different road: the compiler never builds a tree. It walks the tokens once and
writes **bytecode**, a compact list of instructions, and a small machine executes it.
This first lesson fixes what the language is and starts the project with its smallest
piece, reading a program into memory.

## The language

The language is called Quill. It is dynamically typed: a variable has no type, a value
does. There are four kinds of value so far (numbers, booleans, `nil` and strings), and
functions are values too. Here is a program that shows most of it; the finished VM printed
the output below it.

```text
fun fib(n) { if (n < 2) return n; return fib(n - 1) + fib(n - 2); }
print fib(10);

fun counter() {
  var n = 0;
  fun next() { n = n + 1; return n; }
  return next;
}
var a = counter();
print a();
print a();

var s = "run" + "time";
print s;
```

```console
$ ./prog tour.ql
55
1
2
runtime
```

Notice what is not here: no type declarations, no classes, no `for` (the exercises add one
later), and no way to read input. `counter` returns a function that remembers `n` after
`counter` has returned. That one feature, a **closure**, is the hardest thing in the
project and gets its own lesson.

## The grammar

A **grammar** says exactly which token sequences are programs. The notation below is the
one the parsing module used: `*` repeats, `|` chooses, quotes are literal tokens. Each
rule is a promise about a function the compiler will have.

```text
program     = declaration* EOF
declaration = funDecl | varDecl | statement
funDecl     = "fun" IDENT "(" parameters? ")" block
varDecl     = "var" IDENT ( "=" expression )? ";"
statement   = printStmt | ifStmt | whileStmt | returnStmt | block | exprStmt
printStmt   = "print" expression ";"
ifStmt      = "if" "(" expression ")" statement ( "else" statement )?
whileStmt   = "while" "(" expression ")" statement
returnStmt  = "return" expression? ";"
block       = "{" declaration* "}"
exprStmt    = expression ";"

expression  = assignment
assignment  = IDENT "=" assignment | logic_or
logic_or    = logic_and ( "or" logic_and )*
logic_and   = equality ( "and" equality )*
equality    = comparison ( ( "==" | "!=" ) comparison )*
comparison  = term ( ( "<" | "<=" | ">" | ">=" ) term )*
term        = factor ( ( "+" | "-" ) factor )*
factor      = unary ( ( "*" | "/" ) unary )*
unary       = ( "!" | "-" ) unary | call
call        = primary ( "(" arguments? ")" )*
primary     = NUMBER | STRING | "true" | "false" | "nil" | IDENT | "(" expression ")"
```

Read the expression rules from the bottom up and you read **precedence**: `*` binds
tighter than `+`, which binds tighter than `<`, which binds tighter than `==`. The loops
(`( "+" factor )*`) make `+` and `-` **left associative**, so `1 - 2 - 3` is `(1 - 2) - 3`.
Assignment is the one right-associative rule, so `a = b = 3` works.

```quiz
id: grammar-assoc
question: "By the grammar above, what does `print 10 - 4 - 3;` print?"
options:
  - text: "3"
    correct: true
    why: "The term rule loops, so the subtractions group to the left: (10 - 4) - 3 = 3."
  - text: "9"
    why: "That would be 10 - (4 - 3), which needs a right-associative rule. Quill's term rule is a loop, so it groups left."
  - text: "-3"
    why: "Neither grouping gives -3."
  - text: "It is a syntax error"
    why: "Two minus operators in a row is a valid term: the loop in the rule repeats."
explain: "`term = factor ( ( \"+\" | \"-\" ) factor )*` groups left to right, so `10 - 4 - 3` is `(10 - 4) - 3`, which is 3."
```

## The shape of the project

The program is a **library plus a thin `main.c`**. Every piece you write is a `.c` file with a
header, and `main.c` only wires them together. That split is not tidiness for its own sake:
the graders in this module link every `.c` except `main.c` against a test, so a piece that
hides its logic inside `main` could not be tested. By the end of the module the folder holds a
scanner, a compiler, a chunk of bytecode, a stack machine, a value type, strings, a hash
table, frames, closures and a collector:

```text
source.c   read the program into memory           (this lesson)
scanner.c  turn text into tokens                  (lesson 2)
compiler.c turn tokens into bytecode, one pass    (lesson 3)
run.c      the dispatch loop of the stack machine (lesson 4)
object.c   heap objects and strings               (lesson 5)
table.c    a hash table for globals and interning (lesson 6)
frame.c    function calls and their frames        (lesson 7)
upvalue.c  closures that capture variables        (lesson 8)
gc.c       mark and sweep                         (lesson 9)
dispatch.h computed goto                          (lesson 10)
```

Every lesson works the same way. The setup lays down the whole VM as it stood at the end of the
previous lesson, as working reference code, and leaves exactly one file for you to write. The
files you did not write are reference: reading them is part of the lesson, and they may change
under you when a later lesson adds a feature. The file you write is yours; the setup never
overwrites it.

## Reading a program into memory

The first file is the humblest. A program arrives as a stream of bytes, from a file or from
standard input, and nothing says how long it is. You cannot size a buffer in advance, so you
**grow** one: start small, read, and when it is nearly full, double it with `realloc`. The
scanner in the next lesson walks the buffer with a pointer and stops at a NUL byte, so the
buffer must end with `'\0'`, and that terminator needs room too.

```c
#include "source.h"

char *source_read(FILE *f, size_t *len) {
  size_t cap = 256, n = 0;
  char *buf = malloc(cap);
  if (buf == nullptr) exit(1);
  size_t got;
  while ((got = fread(buf + n, 1, cap - n - 1, f)) > 0) {
    n += got;
    if (n + 1 >= cap) {
      cap *= 2;
      buf = realloc(buf, cap);
      if (buf == nullptr) exit(1);
    }
  }
  buf[n] = '\0';
  *len = n;
  return buf;
}
```

`fread(buf + n, 1, cap - n - 1, f)` asks for at most `cap - n - 1` bytes, always one fewer
than the room left, so the last byte is never taken by data. It returns how many it really
read, and `0` means end of file. The function returns a `char *` the caller owns and must
`free`, and reports the byte count through the `len` pointer, because C has no way to return
two values. `main.c` (already written) reads a program, counts it with your second function,
and prints the result:

```c
int source_lines(const char *src, size_t len) {
  int lines = 0;
  for (size_t i = 0; i < len; i++)
    if (src[i] == '\n') lines++;
  if (len > 0 && src[len - 1] != '\n') lines++;
  return lines;
}
```

```console
$ gcc -std=c23 -Wall -Wextra *.c -o prog
$ printf 'print 1 + 2;\nprint 3;\n' | ./prog
bytes=22 lines=2
$ printf 'print 1;' | ./prog
bytes=8 lines=1
$ seq 1 5000 | ./prog
bytes=23893 lines=5000
```

The last line is the one that exercises the growth: 23893 bytes cannot fit in 256. The middle
one has no trailing newline, and still counts as one line, which is why the last `if` exists.

```quiz
id: read-trace
question: "`cap` is 256 and 255 bytes have been read, so `n` is 255. What happens next in `source_read`?"
options:
  - text: "`n + 1 >= cap` is true, so the buffer doubles to 512 before the next `fread`."
    correct: true
    why: "255 + 1 equals 256, so there is no spare byte left for the terminator: it grows first."
  - text: "`fread` is called with a count of 0 and the loop ends."
    why: "The check after reading doubles the buffer first, so the next `fread` is asked for 512 - 255 - 1 bytes."
  - text: "The program writes past the end of the buffer."
    why: "The `- 1` in the `fread` count and the `n + 1 >= cap` check exist exactly to prevent that."
  - text: "`realloc` fails because the buffer is full."
    why: "realloc grows a block; a full block is the reason to call it."
explain: "The loop keeps one byte in reserve for the NUL. When `n + 1 >= cap` there is no reserve left, so it doubles the buffer before reading more."
```

```task
id: read-the-source
title: Read a program and count its lines
goal: |
  Open `~/lab/project-vm/vm`. The project is laid out and `main.c` is written, but `source.c` is a
  stub that reads nothing. Write two functions in it:

  - `char *source_read(FILE *f, size_t *len)` reads the whole stream into a `malloc`'d buffer that
    grows by doubling, ends in `'\0'`, and stores the byte count in `*len`;
  - `int source_lines(const char *src, size_t len)` counts one line per newline, plus one for a last
    line that has no newline.

  `main.c` prints `bytes=N lines=M` for whatever program it is given. The checks feed it small
  programs, a program with no trailing newline, and 5000 lines.
hints:
  - "Keep one byte in reserve: ask `fread` for `cap - n - 1` bytes and grow when `n + 1 >= cap`."
  - "Write the NUL after the loop: `buf[n] = '\\0';` before you return."
  - "A last line without a newline still counts: add one when `src[len - 1] != '\\n'`."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/the-language.sh
  prepare_the_language
checks:
  - name: Counts the bytes and lines of a small program
    run: printf 'print 1 + 2;\nprint 3;\n' | cy-run /home/learner/lab/project-vm/vm
    expect: bytes=22 lines=2
  - name: A last line with no newline still counts
    run: printf 'print 1;' | cy-run /home/learner/lab/project-vm/vm
    expect: bytes=8 lines=1
  - name: The buffer grows past its first size
    run: |
      D=/home/learner/lab/project-vm/vm
      want="bytes=$(seq 1 5000 | wc -c) lines=5000"
      got=$(seq 1 5000 | cy-run "$D")
      [ "$got" = "$want" ] && echo grows
    expect: grows
  - name: It runs clean under valgrind and still counts
    run: |
      D=/home/learner/lab/project-vm/vm
      printf 'print 1 + 2;\n' | cy-mem "$D"
      printf 'print 1 + 2;\n' | cy-run "$D"
    expect: |
      ok
      bytes=13 lines=1
solution: |
  @include shared/the-language-solve.sh
  solve_the_language
  cd /home/learner/lab/project-vm/vm && printf 'print 1 + 2;\nprint 3;\n' | cy-run .
```

````mistakes
Forget the terminator and the buffer is bytes, not a string. Everything downstream, `printf("%s")`,
`strlen`, the scanner's `*current == '\0'` test, reads past the data into whatever the allocator
left there. Valgrind names it:

```console
$ gcc -std=c23 -Wall -Wextra -g bad.c -o bad && printf "print 1;\n" | valgrind -q ./bad
==110629== Conditional jump or move depends on uninitialised value(s)
==110629==    at 0x485A178: strlen (vg_replace_strmem.c:506)
==110629==    by 0x48DD947: __printf_buffer (vfprintf-process-arg.c:443)
==110629==    by 0x48DE767: __vfprintf_internal (vfprintf-internal.c:1548)
==110629==    by 0x48D2132: printf (printf.c:33)
==110629==    by 0x400129F: main (bad.c:18)
==110629==
9 bytes: print 1;

```

The compiler said nothing, because `fread` into a `char *` is perfectly legal. The bug only
shows up when something reads past `len`. Run every new piece of this project under `cy-mem`
or the sanitizers as you go, because C will not tell you.
````
