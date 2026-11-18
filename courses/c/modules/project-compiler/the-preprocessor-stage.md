---
id: the-preprocessor-stage
title: "The preprocessor"
summary: "Add the stage that runs before the compiler proper: include files and macros, and make the decision whether to write that stage yourself or hand it to the system's cpp."
minutes: 25
objectives:
  - Describe what the preprocessor does to a file before the lexer sees it, and why it works on tokens of text rather than the C grammar
  - Weigh writing a preprocessor against running the system one, and state what each choice costs
  - Run cpp from the compiler, read its output back, and handle its failures
sources:
  - title: "cppreference: preprocessor"
    url: https://en.cppreference.com/w/c/preprocessor
  - title: "GNU cpp manual"
    url: https://gcc.gnu.org/onlinedocs/cpp/
  - title: "popen(3)"
    url: https://man7.org/linux/man-pages/man3/popen.3.html
  - title: "Rui Ueyama: chibicc preprocessor design notes"
    url: https://github.com/rui314/chibicc
resources:
  - title: "Prosser's preprocessing algorithm"
    url: https://www.spinellis.gr/blog/20060626/cpp.algo.pdf
    kind: article
    note: The hide-set algorithm a real preprocessor needs for correct macro expansion, from the committee member who devised it.
  - title: "The C Preprocessor, GNU documentation"
    url: https://gcc.gnu.org/onlinedocs/cpp/Macros.html
    kind: docs
    note: Object-like and function-like macros, stringizing and pasting, in one reference.
---

Before a C compiler compiles anything, another program runs over the file. It pastes in the
contents of every `#include`, replaces every macro with what it stands for, and drops the parts of the
file that `#ifdef` says to skip. What is left is the text that the lexer was written for. Your
compiler has been reading preprocessed text all along, because none of the test programs used the
features that need it. This lesson adds the stage, and a decision that every compiler author makes:
write it, or borrow it.

## What the stage does

The preprocessor does not understand C. It splits a file into words and punctuation, runs three
kinds of directive, and prints what is left. That is why a macro can expand to half a statement.

```text
  #define N 15                      int main() { return 15; }
  int main() { return N; }   ===>

  #define TWICE(x) ((x) * 2)        int main() { return ((10) * 2); }
  #include "defs.h"   (defines LIMIT 10)
  int main() { return TWICE(LIMIT); }
```

`#include "defs.h"` is replaced by the file's contents, which are themselves preprocessed, so
a header can include another. `#define` records a name and what it stands for, and from that line
on every occurrence of the name in the text is replaced, with arguments substituted for the
parameters in the function-like form. `#ifdef`, `#ifndef` and `#else` select which lines
survive, which is how one header works on two platforms, and how the include guard that
every header starts with works: `#ifndef DEFS_H` skips the file the second time it is included.

## Write it, or run it

There are two honest ways to do this.

**Write it.** A preprocessor that is correct on real code is bigger than it sounds. It has to
keep track of line numbers across includes, expand a function-like macro's arguments before
substituting them, handle `#` to turn an argument into a string and `##` to paste two
tokens, avoid expanding a macro inside its own expansion, evaluate the arithmetic in `#if`, and
find headers on a search path. chibicc's preprocessor is on the order of a thousand lines of C, a large fraction of this whole
compiler. Writing it gives you a compiler with no external
dependency and the freedom to give it features of your own.

**Run it.** The system already has one, `cpp`, which is gcc's preprocessor and ships with every
compiler. Running it costs a process and a pipe, and gives you a preprocessor that is correct on
every program gcc is. It makes your compiler depend on a program that might not be installed, and
it means the dialect of preprocessing you accept is gcc's, not yours.

This compiler runs it. The reasons are the course's: the point of this project is code
generation, the preprocessor's rules do not teach you anything the earlier lessons did not, and
the finished compiler has to stay small enough to compile itself in the last lesson. Many teaching compilers
make the same choice. If you want the other half, writing a preprocessor is a natural extension:
nothing after this stage depends on how the text was produced.

The call is one line of shell. `cpp -P` prints the preprocessed text and leaves out the line
markers that say which file each line came from, and `-DMYCC` defines the macro `MYCC`, whose
purpose the last lesson explains:

```console
$ cat tests/s8-include.c; cpp -P -DMYCC tests/s8-include.c; echo ---; cpp -DMYCC tests/s8-include.c | head -n 12
// exit: 20
#include "defs.h"
int main() { return TWICE(LIMIT); }
int helper(int a);
int main() { return ((10) * 2); }
---
# 0 "tests/s8-include.c"
# 0 "<built-in>"
# 0 "<command-line>"
# 1 "/usr/include/stdc-predef.h" 1 3 4
# 0 "<command-line>" 2
# 1 "tests/s8-include.c"

# 1 "tests/defs.h" 1
```

The first command shows the preprocessed result: the header's prototype is there, the macros are
gone, and the comment is dropped, including the `// exit` line the test suite will read. The
second shows what `-P` leaves out, the `# 1 "tests/defs.h" 1` markers that give each line's origin.

## Reading the output back

The compiler needs the output as a string, and `popen` runs a shell command and gives back a pipe
to read its standard output. `main.c` calls the new function instead of `read_file`:

```c
int main(int argc, char **argv) {
    if (argc != 2)
        error("usage: prog file.c");
    char *src = preprocess(argv[1]);
    struct Token *tok = tokenize(src);
    struct Program *prog = parse(tok);
    gen_program(prog);
    return 0;
}
```

and the function itself is your piece. It builds the command with the file name in single quotes,
runs it, reads everything, and checks the exit status when the pipe is closed, so that a missing
header ends the compilation instead of producing a half-empty file:

```c
#include "cc.h"

char *preprocess(char *path) {
    char cmd[1024];
    snprintf(cmd, 1024, "cpp -P -DMYCC '%s'", path);
    void *fp = popen(cmd, "r");
    if (!fp)
        error("cannot run the system preprocessor");
    long cap = 1048576;
    char *buf = calloc(1, cap);
    long n = 0;
    long r = 1;
    while (r > 0) {
        r = fread(buf + n, 1, cap - n - 1, fp);
        n = n + r;
    }
    if (pclose(fp) != 0)
        error("the preprocessor failed");
    return buf;
}
```

`pclose` returns the process's exit status, and a nonzero one means `cpp` failed. Its own
message has already gone to standard error, so the compiler needs to add only that the
preprocessor failed.

## Two consequences

**Line numbers.** The lexer counts lines in the text it was given, which is now the output of
`cpp -P`. A macro that expands to nothing and an `#include` that becomes ten lines change the
count, and the compiler's error messages refer to the preprocessed file. Here is a syntax error on
line 4 of the source:

```console
$ cat -n tests/demo/badline.c; ./prog tests/demo/badline.c > /dev/null; echo status=$?; cpp -P -DMYCC tests/demo/badline.c
     1	#include "defs.h"
     2	#define FIVE 5
     3	int main() {
     4	    return FIVE +;
     5	}
cc: line 3: expected an expression but found ';'
status=1
int helper(int a);
int main() {
    return 5 +;
}
```

The compiler says line 3: that is the line in the text printed last, where the `#include` became
one line and the `#define` vanished. Real compilers keep the line markers and translate them, so
that the message names the original line. Doing so is a good exercise.

**System headers.** `#include <stdio.h>` works, in the sense that `cpp` finds and expands the
header. The result is thousands of lines of declarations full of extensions that a small
parser does not know: `__attribute__`, `__extension__`, `__restrict`, inline assembly labels. The
parser stops:

```console
$ ./prog tests/demo/sysinc.c > /dev/null; echo status=$?
cc: unexpected character in the source
status=1
```

The compiler's own programs do what the earlier test programs did, and declare the one or two
library functions they call by hand, `int putchar(int c);`. That is also what `cc.h` does under
`#else`, which is the next-to-last piece of the puzzle.

```quiz
id: pp-trace
question: "After preprocessing, what does the lexer see for `#define N 15` followed by `int main() { return N; }`?"
options:
  - "Both lines unchanged, with the macro resolved later by the parser"
  - text: "`int main() { return 15; }`, with the `#define` line gone"
    correct: true
    why: "The directive is consumed, and every N in the text after it is replaced by 15 before the lexer runs."
  - "`int main() { return N; }` and a table of macros"
  - "`int main() { return 0; }`"
explain: "The preprocessor works on text before the compiler proper. By the time the lexer runs, no directive and no macro name is left."
```

```quiz
id: pp-guard
question: "A header starts with `#ifndef DEFS_H` and `#define DEFS_H`, and ends with `#endif`. What does that do when two files include it into the same program?"
options:
  - "Nothing; the compiler removes duplicate declarations"
  - text: "The second inclusion expands to nothing, because DEFS_H is already defined"
    correct: true
    why: "The first inclusion defines DEFS_H, so the second `#ifndef` skips everything up to `#endif`."
  - "The second inclusion is an error"
  - "The header is included only once per project by the linker"
explain: "An include guard is a conditional that is true only the first time. It stops a header's declarations from appearing twice in one translation unit."
```

```quiz
id: pp-choice
question: "What is the most honest cost of running the system's `cpp` instead of writing a preprocessor?"
options:
  - "The compiled programs run slower"
  - text: "The compiler depends on cpp being installed and accepts gcc's dialect of preprocessing"
    correct: true
    why: "You trade an external dependency and control of the dialect for a large amount of code you do not have to write and a preprocessor that is already correct."
  - "Macros no longer work"
  - "The assembly output is larger"
explain: "Nothing about the generated code changes. What changes is what the compiler depends on and who decides the exact preprocessing rules."
```

## Write the preprocessor stage

```task
id: run-cpp
title: Run the system preprocessor
goal: |
  In `~/lab/project-compiler/cc`, `main.c` calls `preprocess(path)` and gets the text to compile,
  but `cpp.c` is a stub that reads the file as it is, so `#define` and `#include` reach the lexer
  and fail. Write `preprocess`:

  - build the command `cpp -P -DMYCC 'PATH'` in a buffer with `snprintf`;
  - run it with `popen(cmd, "r")` and stop with `error(...)` if that fails;
  - read the whole output into a buffer with `fread`, until it returns 0;
  - `pclose` the pipe and stop with `error(...)` if its status is not 0;
  - return the buffer.

  Test with `sh cc-run.sh tests/s8-define.c`, which should print `exit=15`. The prototypes of
  `popen`, `pclose` and `fread` are already in `cc.h`.
hints:
  - "`char cmd[1024];` then `snprintf(cmd, 1024, \"cpp -P -DMYCC '%s'\", path);`."
  - "`calloc(1, cap)` gives a zeroed buffer, so the text is NUL-terminated as long as you leave one byte spare: `fread(buf + n, 1, cap - n - 1, fp)`."
  - "`void *fp = popen(cmd, \"r\");` keeps the FILE pointer without needing the type in the compiler's own subset."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/the-preprocessor-stage.sh
  prepare_the_preprocessor_stage
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: Object-like and function-like macros expand
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s8-define.c && sh cc-run.sh tests/s8-macrofn.c
    expect: "exit=15\nexit=14"
  - name: Includes are pasted in, including the same header twice
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s8-include.c && sh cc-run.sh tests/s8-twice.c
    expect: "exit=20\nexit=20"
  - name: Conditional compilation selects lines, and MYCC is defined
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s8-ifdef.c && sh cc-run.sh tests/s8-ifndef.c
    expect: "exit=1\nexit=3"
  - name: A missing header stops the compiler with a nonzero status
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && printf '#include "nope.h"\nint main() { return 0; }\n' > /tmp/pc-missing.c && ./prog /tmp/pc-missing.c >/dev/null 2>&1; echo $?
    expect: "1"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > cpp.c <<'C'
  #include "cc.h"

  char *preprocess(char *path) {
      char cmd[1024];
      snprintf(cmd, 1024, "cpp -P -DMYCC '%s'", path);
      void *fp = popen(cmd, "r");
      if (!fp)
          error("cannot run the system preprocessor");
      long cap = 1048576;
      char *buf = calloc(1, cap);
      long n = 0;
      long r = 1;
      while (r > 0) {
          r = fread(buf + n, 1, cap - n - 1, fp);
          n = n + r;
      }
      if (pclose(fp) != 0)
          error("the preprocessor failed");
      return buf;
  }
  C
  cy-build .
  sh cc-run.sh tests/s8-define.c
```

## When it goes wrong

````mistakes
**Skipping the stage.** If `preprocess` hands the raw file to the lexer, the first `#` is a
character the lexer has no rule for:

```console
$ cat tests/s8-define.c; ./bad/prog tests/s8-define.c; echo status=$?
// exit: 15
#define N 15
int main() { return N; }
cc: unexpected character in the source
status=1
```

That is the stub's behavior, and a good reminder that the lexer's message is only as helpful as
what it was written to notice.

**A header that is not there.** The directive is cpp's, so the first message is cpp's, in gcc's
format, and the second is the compiler's:

```console
$ ./prog tests/demo/missing.c > /dev/null; echo status=$?
tests/demo/missing.c:1:10: fatal error: missing.h: No such file or directory
    1 | #include "missing.h"
      |          ^~~~~~~~~~~
compilation terminated.
cc: the preprocessor failed
status=1
```

Ignoring `pclose`'s status would let the compiler carry on with an empty program and report a
confusing error about `main` instead of the missing file.
````
