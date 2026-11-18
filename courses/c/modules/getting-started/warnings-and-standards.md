---
id: warnings-and-standards
title: Warnings and standards
summary: "The compiler stays quiet by default and lets real mistakes through. Turn on -std=c23 -Wall -Wextra -pedantic, read what it then says, and treat a warning as the compiler telling you something you want to know."
minutes: 14
objectives:
  - Build with -std=c23 -Wall -Wextra -pedantic and say what each flag turns on
  - Read a warning as information about a real bug, not noise to silence
  - Fix a program until it builds clean under the full warning set
sources:
  - title: "GCC: Options to Request or Suppress Warnings"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "Clang: Controlling Errors and Warnings"
    url: https://clang.llvm.org/docs/UsersManual.html#controlling-errors-and-warnings
resources:
  - title: "GCC: Options Controlling C Dialect"
    url: https://gcc.gnu.org/onlinedocs/gcc/C-Dialect-Options.html
    kind: docs
    note: What -std selects, and the difference between the ISO modes and the GNU ones.
---

By default a compiler says almost nothing. It will build code that is legal but
obviously a mistake, and hand you a program that misbehaves at run time instead of a
message at build time. That silence is a choice you can turn off. The four flags in
this lesson make the compiler say what it already knows, and a warning it prints is
the cheapest bug report you will ever get: found before the program ran, pointing at
the exact line.

## The four flags

Write them on every build in this course:

- `-std=c23` fixes the language to the 2024 standard, so the compiler judges your code
  by the rules this course teaches and does not quietly allow an older dialect's
  habits.
- `-Wall` turns on the common warnings. The name says "all" but it is really "the ones
  worth having on always."
- `-Wextra` adds a second batch that catches subtler mistakes, including some that are
  legal C but almost always wrong.
- `-pedantic` warns wherever you have strayed from standard C into a compiler
  extension, which matters when the code must build elsewhere.

## A warning is information

Here is a program that builds and runs. With no flags, the compiler says nothing:

```c
#include <stdio.h>

int main(void) {
    int total = 42;
    int leftover = 7;
    printf("total is %d\n", total);
    return 0;
}
```

```console
$ gcc warn.c -o warn
$
```

Silence. Now turn the flags on:

```console
$ gcc -std=c23 -Wall -Wextra -pedantic warn.c -o warn
warn.c: In function 'main':
warn.c:5:9: warning: unused variable 'leftover' [-Wunused-variable]
    5 |     int leftover = 7;
      |         ^~~~~~~~
```

The message has four parts you will read the same way every time: the place
(`warn.c:5:9`, line 5, column 9), the kind (`warning`), the problem in words (`unused
variable 'leftover'`), and in brackets the flag that found it (`-Wunused-variable`).
The caret under `leftover` points at the exact token. Here the warning is mild, a
variable you declared and never used, but it often means you meant to use it and wrote
the wrong name somewhere. Either way the fix is to read the line and decide, not to
switch the flag off.

## When the warning is the bug

`-Wextra` earns its place here. This program looks obviously correct:

```c
#include <stdio.h>

int main(void) {
    int pending = -1;
    unsigned int jobs = 3;
    if (pending < jobs) {
        printf("there is less work than expected\n");
    }
    return 0;
}
```

`-1` is less than `3`, so you expect the line to print. It does not:

```console
$ gcc -std=c23 -Wall -Wextra compare.c -o compare
compare.c: In function 'main':
compare.c:6:17: warning: comparison of integer expressions of different signedness: 'int' and 'unsigned int' [-Wsign-compare]
    6 |     if (pending < jobs) {
      |                 ^
$ ./compare
$
```

Nothing printed. When you compare a signed `int` with an **unsigned** value (one that
cannot be negative), C converts the signed side to unsigned first, and `-1` becomes a
very large positive number, far above `3`. So the comparison is false and the branch
is skipped. You will learn the exact rule for this in the types module; the point now
is that `-Wsign-compare` caught a real bug that produced no error and no crash, only a
wrong answer. Without `-Wextra` you would have debugged the silence yourself.

## What `-pedantic` adds

`-pedantic` is about portability: it flags code that this compiler accepts as an
extension but standard C does not. A stray semicolon at file scope is the classic
example:

```c
#include <stdio.h>
;
int main(void) {
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -pedantic ped.c -o ped
ped.c:2:1: warning: ISO C does not allow extra ';' outside of a function [-Wpedantic]
    2 | ;
      | ^
```

GCC would compile that semicolon without complaint, because GCC allows it as an
extension. `-pedantic` tells you the standard does not, so another compiler might
reject it. The flag is how you keep code honest to C itself rather than to one
compiler's generosity.

```quiz
id: warning-anatomy
question: "In `warn.c:5:9: warning: unused variable 'leftover' [-Wunused-variable]`, what is the part in square brackets?"
options:
  - text: The warning flag that found it, which you could turn off or, better, act on.
    correct: true
    why: GCC and Clang name the controlling flag in brackets so you know what raised it.
  - text: The line and column of the problem.
    why: That is the `5:9` near the front; the brackets hold the flag name.
  - text: An error code you look up with a separate tool.
    why: It is the flag that controls this diagnostic, such as `-Wno-unused-variable` to silence it.
  - text: The severity, higher numbers being worse.
    why: The severity is the word `warning`; the brackets name the flag.
explain: "The bracketed `-Wunused-variable` is the flag controlling this warning. Reading it tells you which rule fired and, if you ever had to, how to adjust it."
```

```quiz
id: sign-compare-trace
question: "With `int pending = -1;` and `unsigned int jobs = 3;`, why does `if (pending < jobs)` skip its block?"
options:
  - text: "`pending` is converted to unsigned, turning -1 into a large positive value that is not less than 3."
    correct: true
    why: Comparing signed with unsigned converts the signed side to unsigned first, and -1 wraps to a huge number.
  - text: "The compiler refuses to compare different types, so the block never runs."
    why: It compiles (with a warning) and runs; the comparison is simply false, not skipped by a type error.
  - text: "`-1 < 3` is false in C regardless of types."
    why: With two signed ints it would be true. The unsigned operand is what changes the result.
  - text: "`printf` returns before the comparison."
    why: The comparison happens first; it evaluates to false, so `printf` is never reached.
explain: "`-Wsign-compare` warns precisely because the conversion makes the comparison mean something other than it reads. This is why -Wextra is always on in this course."
```

## Make it build clean

```task
id: warnings-clean
title: Clear every warning
goal: |
  `~/lab/getting-started/levels` has a `main.c` that builds but is not clean under the
  course flags: it has an unused variable and a signed/unsigned comparison. Fix both so
  that it builds with no warnings and still prints `total 6`. Do not switch any warning
  off; change the code. The check uses `cy-build`, which builds with `-Wall -Wextra`
  and prints `ok` only when nothing is warned.
hints:
  - "Delete the variable that is declared and never used."
  - "Make the loop counter and its bound the same signedness: a plain `int` bound, or count a fixed number of times."
folder: /home/learner/lab/getting-started/levels
setup: |
  mkdir -p /home/learner/lab/getting-started/levels
  if [ ! -f /home/learner/lab/getting-started/levels/main.c ]; then
    cat > /home/learner/lab/getting-started/levels/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int total = 0;
      int bonus = 10;
      unsigned int rounds = 4;
      for (int i = 0; i < rounds; i++) {
          total = total + i;
      }
      printf("total %d\n", total);
      return 0;
  }
  C
  fi
checks:
  - name: the build is clean under -Wall -Wextra
    run: cy-build /home/learner/lab/getting-started/levels
    expect: ok
  - name: the program still prints total 6
    run: cy-run /home/learner/lab/getting-started/levels
    expect: total 6
solution: |
  cd /home/learner/lab/getting-started/levels
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int total = 0;
      for (int i = 0; i < 4; i++) {
          total = total + i;
      }
      printf("total %d\n", total);
      return 0;
  }
  C
  cy-build .
```

````mistakes
There is a wrong way to make a warning go away: silence it. GCC and Clang let you turn
a single warning off by name, and it is tempting when the flag seems fussy.

```console
$ gcc -std=c23 -Wall -Wextra -Wno-sign-compare compare.c -o compare
$
```

The warning is gone and the bug is not. `-Wno-sign-compare` told the compiler to stop
reporting exactly the mistake that made the program wrong. The counterpart habit,
`-Werror`, turns every warning into a hard error so a build cannot finish while one
remains; a later module makes that the policy. Until then, read each warning and fix
the code it points at. A clean build under the four flags is the goal, reached by
changing the program, never by telling the compiler to look away.
````
