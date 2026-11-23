---
id: self-hosting
title: "Self-hosting"
summary: "Compile the compiler with itself, build it again with the result, and prove that the second and third builds are the same bytes."
minutes: 30
objectives:
  - Define the three stages of a bootstrap and say why stage 2 is compared with stage 3
  - Explain what it takes for a compiler's own source to be in the language it compiles
  - Reach a fixed point with a build script, and say honestly what that does and does not show
sources:
  - title: "Ken Thompson: Reflections on Trusting Trust"
    url: https://www.cs.cmu.edu/~rdriley/487/papers/Thompson_1984_ReflectionsonTrustingTrust.pdf
  - title: "GCC internals: bootstrap and the three-stage build"
    url: https://gcc.gnu.org/install/build.html
  - title: "Nora Sandler: Writing a C Compiler"
    url: https://norasandler.com/2017/11/29/Write-a-Compiler.html
  - title: "cmp(1)"
    url: https://man7.org/linux/man-pages/man1/cmp.1.html
resources:
  - title: "Bootstrappable builds"
    url: https://bootstrappable.org/
    kind: article
    note: The project of building a whole system from a tiny trusted seed, the long version of this lesson.
  - title: "chibicc"
    url: https://github.com/rui314/chibicc
    kind: tool
    note: A compiler of this size that compiles itself; its final commits do what this lesson does, with more of C.
---

For nine lessons the compiler has been built by gcc and has compiled test programs. In this one it compiles
itself. A compiler that can compile its own source is called *self-hosting*, and it is the
oldest test that a language implementation is real: the compiler is a large program, and if it
can build a large program, it is a compiler.

## The question, and the three stages

The source of your compiler is fifteen files of C. So far gcc compiled them into `prog`. Now give
the same files to `prog` and see what it makes:

```text
  stage 1   gcc compiles the compiler's source                  ->  ./prog
  stage 2   ./prog  (stage 1) compiles the same source          ->  s2/cc
  stage 3   s2/cc   (stage 2) compiles the same source again    ->  s3/cc
```

Stage 2 is already a milestone: a compiler built by your compiler, not by gcc. But the
interesting comparison is not stage 1 against stage 2. Those two programs were made by different
code generators, gcc's and yours, so their machine code differs for good reasons. Stage 2 and
stage 3, though, were made by the same *algorithm*: stage 2 is a compiled copy of your compiler, so
when it compiles the source it performs the steps your compiler performs. If the compiler is
deterministic, stage 3 must be byte for byte the same as stage 2. This is a *fixed point*: compile
the compiler with the compiler, and you get the compiler back. GCC's own build does the same
three-stage comparison.

## The source must be in the language

For all this to work, the fifteen files must be written in the subset your compiler accepts. The
compiler's author has had to follow that rule since the first lesson, whether or not it showed. This is the list
of what the source uses and what it never does:

```text
  uses       int, char, long, void, struct, pointers, arrays, calls with up to 6 arguments,
             if/else, while, for, && || !, sizeof, string and character literals, globals
  never      switch, ++ and +=, ?:, casts, typedef, enum, unsigned, floats, function pointers,
             static, break and continue, bit operations, the % operator
```

There is no deep reason for the second list other than that this compiler does not read those
things, so the compiler's own code avoids them. A search of the source finds none of them:

```console
$ grep -nE '(switch|typedef|enum|unsigned|static|double|float) ' *.c | wc -l; grep -nE '[a-z]\+\+|\+=|-=|\?' *.c | grep -v '"' | wc -l; grep -nE 'break|continue' *.c | wc -l
0
0
0
```

So the source writes `i = i + 1` for `i++`, a flag for `break`, `#define`
for `enum`. This is also the honest limit of what you built. It compiles a small, real subset of C,
not arbitrary C programs:

```console
$ ./prog tests/demo/inc.c; ./prog tests/demo/mod.c
cc: line 1: expected an expression but found ';'
cc: line 1: expected ';' but found '%'
```

The part of the source that touches the outside world needs one more trick. When gcc compiles
the compiler, `#include <stdio.h>` supplies the declarations of `printf` and the rest. Your compiler
cannot read the system headers, as the preprocessor lesson showed. So `cc.h` has two branches:

```console
$ sed -n 5,28p cc.h
#ifndef MYCC
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#else
#define NULL 0
int printf(char *fmt, ...);
int dprintf(int fd, char *fmt, ...);
int snprintf(char *buf, long n, char *fmt, ...);
void *malloc(long n);
void *calloc(long n, long size);
int strcmp(char *a, char *b);
int strncmp(char *a, char *b, long n);
long strlen(char *s);
void *memcpy(void *dst, void *src, long n);
void exit(int code);
int open(char *path, int flags, ...);
long read(int fd, void *buf, long n);
void *popen(char *cmd, char *mode);
int pclose(void *fp);
long fread(void *buf, long size, long n, void *fp);
```

Everything under `#ifndef MYCC` is the real headers, seen by gcc. Under `#else` are your own
one-line prototypes for the dozen library functions the compiler calls: `printf`, `calloc`,
`popen` and the rest, written in the subset. The preprocessor step in the last lesson runs
`cpp -DMYCC`, which defines the macro and selects them. One source, two readers.

## The script

Stage 2 is made by running `./prog` on each `.c` file, collecting the fifteen assembly files, and
assembling and linking them with the system tools. The script, which is the code you write:

```sh
#!/bin/sh
# Stage 1 is gcc's build of this compiler (./prog). Stage 2 is that compiler compiling its own
# source; stage 3 is stage 2 compiling the same source again.
set -e

build_stage() {
    compiler=$1
    dir=$2
    rm -rf "$dir"
    mkdir -p "$dir"
    for f in *.c; do
        "$compiler" "$f" > "$dir/${f%.c}.s"
    done
    (cd "$dir" && for s in *.s; do as "$s" -o "${s%.s}.o"; done && gcc *.o -o cc)
}

gcc -std=c23 -Wall -Wextra *.c -o prog
build_stage ./prog s2
build_stage ./s2/cc s3
cmp s2/cc s3/cc && echo "stage 2 and stage 3 are identical"
```

`build_stage` takes a compiler and a directory, writes `dir/NAME.s` for every source file, then
assembles each into a named object and links the objects into `dir/cc`. The main part builds
stage 1 with gcc, then stage 2 with stage 1, then stage 3 with stage 2, and compares.

```console
$ sh selfhost.sh; echo status=$?
stage 2 and stage 3 are identical
status=0
```

The two programs are the same file: here are their hashes, and how stage 1 compares:

```console
$ sha256sum s2/cc s3/cc; cmp prog s2/cc; ls -l prog s2/cc | awk '{print $5, $9}'
ad60a3d78f8c7f46c61da1182c7e258b1eecab38455ea7981eaf436d14d3668c  s2/cc
ad60a3d78f8c7f46c61da1182c7e258b1eecab38455ea7981eaf436d14d3668c  s3/cc
prog s2/cc differ: char 25, line 1
40824 prog
55344 s2/cc
```

Stage 1, the gcc build, is 40,824 bytes and stage 2 is 55,344; they differ from the 25th byte on, which
is no surprise, because a different code generator wrote them. Stage 2 and stage 3 are identical to the last byte. And the stage 3 compiler is a
compiler you can use: it passes the whole suite from the last lesson.

```console
$ sh selfhost.sh; CC=s3/cc sh run-tests.sh
stage 2 and stage 3 are identical
103 passed, 0 failed
```

## The first attempt will not match

The script assembles each file with `as` into a named object, and links with `gcc`. The shorter
way is `gcc s2/*.s -o s2/cc`, which lets the gcc driver run the assembler itself. It builds, and
the fixed point fails:

```sh
set -e
mkdir -p s2 s3
for f in *.c; do ./prog $f > s2/${f%.c}.s; done
gcc s2/*.s -o s2/cc
for f in *.c; do ./s2/cc $f > s3/${f%.c}.s; done
gcc s3/*.s -o s3/cc
cmp s2/cc s3/cc && echo identical
```

```console
$ rm -rf s2 s3; sh bad-selfhost.sh; echo status=$?; strings -a s2/cc | grep -m1 '^cc.*\.o$'; strings -a s3/cc | grep -m1 '^cc.*\.o$'
s2/cc s3/cc differ: char 51754, line 106
status=1
ccJgFCje.o
ccK0taAW.o
```

The two binaries differ in one place, and `strings` shows where. The assembler's output file
for each `.s` is a temporary file in `/tmp` with a random name, such as `ccJgFCje.o`, and the
object file records its own name in the symbol table. Two builds, two sets of random names, two
different binaries from the same machine code. Assembling into objects with fixed names removes the
only difference, and the fixed point appears. Reproducible builds are the discipline of finding
every such accident.

## What it proves, and what it does not

Be exact about the claim. The fixed point shows that your compiler, as a program, compiles its
source to a program that behaves the same: stage 2 and stage 3 agree. It does not show the
compiler is *correct*. A compiler with a bug that is consistent would still reproduce itself,
which is Ken Thompson's point in "Reflections on Trusting Trust": a compiler can carry a flaw
forever, invisibly, because each generation is compiled by the previous one. Correctness comes
from the suite, and the self-compile is one more, large, test of it: a 1,500 line program in your
own subset ran correctly under your own code generator, a thing a handful of unit tests cannot do.

It is also not independence. The compiler still shells out to `cpp`, and the assembler `as` and
the linker `ld` do the last two steps. Replacing those is what the stages in a toolchain's
history mean by "bootstrapped from nothing", and is outside this course.

```quiz
id: self-which-stages
question: "Why does the check compare stage 2 with stage 3 and not stage 1 with stage 2?"
options:
  - "Stage 1 is too slow to compare"
  - text: "Stage 1 was produced by gcc's code generator and stage 2 by yours, so they differ for legitimate reasons. Stages 2 and 3 were both produced by your code generator"
    correct: true
    why: "Only a comparison between two builds made by the same compiler algorithm can be expected to match exactly."
  - "gcc does not allow its output to be compared"
  - "Stage 1 has no symbol table"
explain: "A fixed point means compiling the compiler with itself reproduces itself. Stage 2 is the first build made by your compiler, so stage 2 against stage 3 is the first fair comparison."
```

```quiz
id: self-differ
question: "The script reports that `s2/cc` and `s3/cc` differ. Which is the most useful first step?"
options:
  - "Assume the fixed point is impossible and stop"
  - text: "Compare the assembly files, and then the binaries byte by byte, to find where the difference starts"
    correct: true
    why: "If the .s files match and the binaries do not, the difference is in the assembler or linker step, not the compiler, as with the temporary object names."
  - "Rebuild with more optimization"
  - "Delete the s3 directory and run it again, hoping for luck"
explain: "Two stages of a deterministic compiler should be identical. A difference has a cause, and diffing the intermediate files narrows it to one stage."
```

```quiz
id: self-mycc
question: "Why does `cc.h` have a branch for `MYCC` that declares `printf`, `calloc` and the others by hand?"
options:
  - "Because gcc does not provide those functions"
  - text: "Because the compiler cannot read the system headers, so its own source declares the library functions it calls"
    correct: true
    why: "The headers use extensions outside the subset. Declaring each function in one line avoids them."
  - "To make the compiled programs faster"
  - "Because `#include` is not allowed in the subset"
explain: "gcc reads the real headers. The compiler, compiling itself, is run with MYCC defined and sees one-line prototypes it can parse."
```

## Write the bootstrap

```task
id: bootstrap
title: Compile the compiler with itself
goal: |
  In `~/lab/project-compiler/cc`, the compiler is complete and `selfhost.sh` is a stub that
  stops. Write a POSIX shell script that does the bootstrap:

  - build stage 1 with `gcc -std=c23 -Wall -Wextra *.c -o prog`;
  - stage 2: in a directory `s2`, compile every `.c` file with `./prog`, writing `s2/NAME.s`,
    assemble each into `s2/NAME.o` with `as`, and link them with `gcc` into `s2/cc`;
  - stage 3: the same into `s3`, with `./s2/cc` as the compiler;
  - compare `s2/cc` and `s3/cc` with `cmp`, and print a line if they are identical.

  Run the assembler yourself into named objects: `gcc s2/*.s` embeds random temporary names and
  the two binaries will not match. When `sh selfhost.sh` prints that the stages are identical, run
  `CC=s3/cc sh run-tests.sh` to see the stage 3 compiler pass the suite.
hints:
  - "Write `build_stage compiler dir` once and call it twice: `build_stage ./prog s2` and `build_stage ./s2/cc s3`."
  - "Inside the directory, `for s in *.s; do as \"$s\" -o \"${s%.s}.o\"; done` assembles each file to an object named after it."
  - "`cmp s2/cc s3/cc` exits 0 only when the files are identical, so `cmp s2/cc s3/cc && echo identical` prints on success."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/self-hosting.sh
  prepare_self_hosting
checks:
  - name: Stage 2 and stage 3 are byte-for-byte identical
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh selfhost.sh >/dev/null 2>&1; cmp s2/cc s3/cc && echo identical
    expect: identical
  - name: Both stages were built from assembly the compiler wrote, one file per source file
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh selfhost.sh >/dev/null 2>&1; ls s2/*.s s3/*.s | wc -l
    expect: "30"
  - name: Stage 2 is a different program from the gcc build
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh selfhost.sh >/dev/null 2>&1; cmp -s prog s2/cc || echo different
    expect: different
  - name: The stage 3 compiler passes the whole suite
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh selfhost.sh >/dev/null 2>&1; CC=s3/cc sh run-tests.sh | tail -n 1
    expect: 103 passed, 0 failed
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > selfhost.sh <<'C'
  #!/bin/sh
  # The compiler emits x86-64 assembly, so every binary here is x86-64 and runs under cy-x86.
  # Stage 1 is gcc's build of this compiler (./prog). Stage 2 is that compiler compiling its own
  # source; stage 3 is stage 2 compiling the same source again.
  set -e

  build_stage() {
      compiler=$1
      dir=$2
      rm -rf "$dir"
      mkdir -p "$dir"
      for f in *.c; do
          cy-x86 "$compiler" "$f" > "$dir/${f%.c}.s"
      done
      (cd "$dir" && for s in *.s; do x86_64-linux-gnu-as "$s" -o "${s%.s}.o"; done && x86_64-linux-gnu-gcc *.o -o cc)
  }

  x86_64-linux-gnu-gcc -std=c23 -Wall -Wextra *.c -o prog
  build_stage ./prog s2
  build_stage ./s2/cc s3
  cmp s2/cc s3/cc && echo "stage 2 and stage 3 are identical"
  C
  sh selfhost.sh
  CC=s3/cc sh run-tests.sh
```

## When it goes wrong

````mistakes
Binaries that differ although the compiler is deterministic. Everything the build
tools record is part of the output: here the names of temporary files. Before blaming the
compiler, compare the assembly files with `cmp`; when those match and the binaries do not,
the difference is in a later tool, as in the `gcc s2/*.s` build above.

A feature the compiler does not read, used in its own source. The day someone writes `i++` in
the compiler, stage 1 (gcc) builds it and stage 2 does not, because stage 1 parsed what the compiler
cannot:

```console
$ ./prog tests/demo/inc.c; ./prog tests/demo/mod.c
cc: line 1: expected an expression but found ';'
cc: line 1: expected ';' but found '%'
```

The first message is `i++` read as `i + +;`, and the second is the modulo operator, which this
compiler has not learned. Both are an unsupported feature, and both stop at the first place the
compiler's own grammar fails. The cure is either to teach the compiler the feature, a good
exercise, or to leave it out of the compiler's source.
````
