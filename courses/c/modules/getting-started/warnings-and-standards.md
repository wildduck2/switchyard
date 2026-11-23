---
id: warnings-and-standards
title: Warnings and standards
summary: "By default the compiler stays quiet and lets real mistakes through. Turn on -std=c23 -Wall -Wextra -pedantic, read what it reports, and treat each warning as information about your code."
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

By default a compiler says almost nothing. It builds code that is legal but clearly a
mistake, and you find out only when the program misbehaves at run time. You can turn
that silence off. The four flags in this lesson make the compiler report what it
already knows. A warning is the cheapest bug report you will get, because it arrives
before the program runs and points at the exact line.

## The four flags

Write them on every build in this course:

- `-std=c23` selects the 2024 standard, ISO C23, in place of each compiler's default
  dialect. GCC's default is its own GNU variant of C23 and Clang's is an older standard,
  so this flag puts both compilers on the rules this course teaches.
- `-Wall` turns on a common set of warnings. Despite the name it is not every warning,
  only the ones worth having on all the time.
- `-Wextra` adds a second batch that catches subtler mistakes, including some that are
  legal C but almost always wrong.
- `-pedantic` warns wherever your code uses a compiler extension instead of standard C,
  which matters when the code must build with another compiler.

## A warning is information

This program builds and runs, and with no flags the compiler says nothing about it:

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

Now turn the flags on:

```console
$ gcc -std=c23 -Wall -Wextra -pedantic warn.c -o warn
warn.c: In function 'main':
warn.c:5:9: warning: unused variable 'leftover' [-Wunused-variable]
    5 |     int leftover = 7;
      |         ^~~~~~~~
```

The first line, `warn.c: In function 'main':`, says which function the message is
about. The warning itself has four parts, read the same way every time. The place is
`warn.c:5:9`, line 5, column 9. The kind is `warning`. The problem in words is `unused
variable 'leftover'`. The flag that found it is in brackets, `-Wunused-variable`. The
last two lines repeat line 5 of the source, with a caret and an underline under
`leftover`. This warning is mild, a variable you declared and never used. It often
means you meant to use the variable and typed the wrong name somewhere else. Either
way, read the line and decide what the code should be, instead of switching the flag
off.

## When the warning is the bug

The next program shows why `-Wextra` is on the list. It looks correct:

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

The program printed nothing. The warning names the two types it compared, `'int'` and
`'unsigned int'`, and the caret points at the `<`. When you compare a signed `int`
with an unsigned value, one that cannot be negative, C converts the signed side to
unsigned first. `-1` becomes a very large positive number, far above `3`, so the
comparison is false and the branch is skipped. [[types-and-arithmetic]] covers the
exact rule. What matters now is that `-Wsign-compare` caught a real bug that caused no
error and no crash, only a wrong answer. Without `-Wextra` you would have had to find
it yourself.

## What `-pedantic` adds

`-pedantic` is about portability. It flags code that this compiler accepts as an
extension but standard C does not allow. A stray semicolon outside any function is a
common example:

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

Without `-pedantic`, GCC compiles that semicolon silently, because it allows an empty
declaration as an extension. With the flag, it tells you the standard does not, so
another compiler might reject the file. The flag keeps your code within standard C,
instead of within what one compiler happens to accept.

```quiz
id: warning-anatomy
question: "In `warn.c:5:9: warning: unused variable 'leftover' [-Wunused-variable]`, what is the part in square brackets?"
options:
  - text: The warning flag that found it, which you could turn off or, better, act on.
    correct: true
    why: GCC and Clang name the controlling flag in brackets so you know what raised it.
  - text: The line and column of the problem.
    why: That is the `5:9` near the front. The brackets hold the flag name.
  - text: An error code you look up with a separate tool.
    why: It is the flag that controls this diagnostic. Its `-Wno-unused-variable` form would silence it.
  - text: The severity, higher numbers being worse.
    why: The severity is the word `warning`. The brackets name the flag.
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
    why: It compiles with a warning and runs. The comparison is false, which is why the block is skipped.
  - text: "`-1 < 3` is false in C regardless of types."
    why: With two signed ints it would be true. The unsigned operand is what changes the result.
  - text: "`printf` returns before the comparison."
    why: The comparison happens first. It is false, so `printf` is never reached.
explain: "`-Wsign-compare` warns because the conversion makes the comparison mean something other than what it says. That is why `-Wextra` is always on in this course."
```

## Make it build clean

```task
id: warnings-clean
title: Clear every warning
goal: |
  `~/lab/getting-started/levels` has a `main.c` that builds but is not clean under the
  course flags. It has an unused variable and a comparison between a signed and an
  unsigned value. Fix both so that it builds with no warnings and still prints
  `total 6`. Change the code instead of switching any warning off. The first check uses
  `cy-build`, which builds with `-std=c23 -Wall -Wextra` and prints `ok` only when
  nothing at all is warned. The second runs the program with `cy-run`.
hints:
  - "Delete the variable that is declared and never used."
  - "Give the loop counter and its bound the same signedness, for example by making `rounds` a plain `int`."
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
One way to make a warning go away is wrong, and that is to silence it. GCC and Clang
let you turn off a single warning by name, which is tempting when a flag seems fussy:

```console
$ gcc -std=c23 -Wall -Wextra -Wno-sign-compare compare.c -o compare
$
```

The warning is gone, and the bug is still there. `-Wno-sign-compare` told the compiler
to stop reporting the mistake that made the program wrong. The opposite habit is
`-Werror`, which turns every warning into an error, so a build cannot finish while a
warning remains. A later module makes that the policy. Until then, read each warning
and fix the code it points at. The goal is a clean build under the four flags, reached
by changing the program.
````
