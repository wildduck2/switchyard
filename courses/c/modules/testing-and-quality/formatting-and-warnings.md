---
id: formatting-and-warnings
title: Formatting and warnings as policy
summary: "Make the machine enforce quality: clang-format rewrites code to one agreed style, and a chosen warning set with -Werror turns a latent bug into a build that refuses to pass."
minutes: 16
objectives:
  - Reformat a file to a project style with clang-format and gate it with --dry-run --Werror
  - Choose a warning set and understand what -Wall and -Wextra each add
  - Make warnings fail the build with -Werror, and scope it to one warning with -Werror=
sources:
  - title: "ClangFormat"
    url: https://clang.llvm.org/docs/ClangFormat.html
  - title: "Clang-Format style options"
    url: https://clang.llvm.org/docs/ClangFormatStyleOptions.html
  - title: "GCC: warning options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "Clang command line reference: diagnostics"
    url: https://clang.llvm.org/docs/ClangCommandLineReference.html
    kind: reference
    note: The full set of -W flags Clang understands, and how -Werror and -Wno- interact.
---

The last two tools in this module are not about finding bugs you wrote but about preventing a
class of them, and about settling an argument no one should have twice. *clang-format* rewrites
code to a single agreed layout, so style stops being a matter of opinion. *Warnings as policy*
makes the compiler's advice mandatory, with a chosen set of warnings promoted to errors, so a
risky construct cannot reach the main branch. Both work the same way, where you pick the rule
once and a machine enforces it on every change.

## clang-format: one style, applied

Formatting C by hand is a waste of attention and a source of noise in diffs. `clang-format`
reads a file and rewrites its whitespace, wrapping and brace placement to a style you configure,
without changing what the code does. The style lives in a `.clang-format` file at the project
root, so every contributor and the CI use the same one. This one takes LLVM's style with
four-space indents and a 90-column limit:

```text
BasedOnStyle: LLVM
IndentWidth: 4
ColumnLimit: 90
```

Take a file, `messy.c`, written with no regard for layout:

```c
#include <stddef.h>
int checksum(const unsigned char*data,size_t n){
int s=0;
  for(size_t i=0;i<n;i++){s+=data[i];}
    return s&0xff;}
```

Running `clang-format` on it prints the reformatted version to standard output, leaving the file
untouched so you can see what it would do:

```console
$ clang-format messy.c
#include <stddef.h>
int checksum(const unsigned char *data, size_t n) {
    int s = 0;
    for (size_t i = 0; i < n; i++) {
        s += data[i];
    }
    return s & 0xff;
}
```

Spacing around operators, four-space indentation, braces on the `for` and one statement per
line all come from the one style file. Add `-i` to rewrite the file in place. For CI you do not
want to rewrite anything, only to fail if a file is not already formatted, which is what
`--dry-run --Werror` does. It reports every place the file differs from the style and exits
non-zero:

```console
$ clang-format --dry-run --Werror messy.c
messy.c:2:33: error: code should be clang-formatted [-Wclang-format-violations]
int checksum(const unsigned char*data,size_t n){
                                ^
messy.c:2:39: error: code should be clang-formatted [-Wclang-format-violations]
int checksum(const unsigned char*data,size_t n){
                                      ^
…
messy.c:5:19: error: code should be clang-formatted [-Wclang-format-violations]
    return s&0xff;}
                  ^
$ echo $?
1
```

It lists one violation for each change it would make, 22 for this file, cut here, and exits 1.
After `clang-format -i messy.c`, the same command prints nothing and exits 0. That exit status
is the gate. A formatting check in CI is this command, and the module's task grades you with
it.

## Warnings as policy

A warning is the compiler telling you something is probably wrong but legal. Ignored, warnings
pile up until a real one hides in the noise. The policy that prevents this is to choose a set of
warnings and make them errors. The sets build on each other. `-Wall` turns on the common
warnings that are almost always right. `-Wextra` adds more that are usually right. This `sum.c`
holds a real hidden bug, a loop counter typed `int` compared against an unsigned `size_t`:

```c
#include <stddef.h>
int sum(const int *a, size_t n) {
    int total = 0;
    for (int i = 0; i < n; i++)   /* signed i compared with unsigned n */
        total += a[i];
    return total;
}
```

`-Wall` alone says nothing, because the warning that catches this lives in `-Wextra`:

```console
$ gcc -std=c23 -Wall -c sum.c -o /dev/null
$ echo $?
0
```

Add `-Wextra` and the warning appears, naming the flag that found it, `-Wsign-compare`:

```console
$ gcc -std=c23 -Wall -Wextra -c sum.c -o /dev/null
sum.c: In function 'sum':
sum.c:4:23: warning: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Wsign-compare]
    4 |     for (int i = 0; i < n; i++)   /* signed i compared with unsigned n */
      |                       ^
```

This is a bug worth stopping. If `n` exceeds `INT_MAX`, the `int` counter overflows, which is
undefined behaviour. A warning is policy only if it is enforced, so add `-Werror`, which turns
every warning into an error and fails the build:

```console
$ gcc -std=c23 -Wall -Wextra -Werror -c sum.c -o /dev/null
sum.c: In function 'sum':
sum.c:4:23: error: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Werror=sign-compare]
    4 |     for (int i = 0; i < n; i++)   /* signed i compared with unsigned n */
      |                       ^
cc1: all warnings being treated as errors
```

The same diagnostic now reads `error` and the flag became `-Werror=sign-compare`. The fix is to
type the counter `size_t i`, so both sides of the comparison are unsigned.

## Where GCC and Clang word it differently

The two compilers find the same bug under the same flag but phrase it differently, and the
carets point at different things. Clang on the same file:

```console
$ clang -std=c23 -Wall -Wextra -c sum.c -o /dev/null
sum.c:4:23: warning: comparison of integers of different signs: 'int' and 'size_t' (aka 'unsigned long') [-Wsign-compare]
    4 |     for (int i = 0; i < n; i++)   /* signed i compared with unsigned n */
      |                     ~ ^ ~
1 warning generated.
```

GCC says "different signedness" and marks the operator, and Clang says "different signs" and
brackets both operands with `~ ^ ~`. The flag name is the same, so a `-Werror=sign-compare`
policy behaves the same on both. Instead of making every warning an error, you can scope it to
the warnings you have decided matter, one at a time:

```console
$ gcc -std=c23 -Wall -Wextra -Werror=sign-compare -c sum.c -o /dev/null
sum.c: In function 'sum':
sum.c:4:23: error: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Werror=sign-compare]
    4 |     for (int i = 0; i < n; i++)   /* signed i compared with unsigned n */
      |                       ^
cc1: some warnings being treated as errors
```

GCC's last line now says "some warnings" instead of "all warnings", because only the named one
became an error. The course grader builds every project with `-Wall -Wextra` and treats a
warning as a failure, so `cy-build` printing anything but `ok` is exactly this policy applied to
your code.

```quiz
id: wall-wextra
question: You build with `gcc -Wall -c sum.c` and get no warning, but a colleague's `gcc -Wall -Wextra -c sum.c` warns about a signed/unsigned comparison. Why the difference?
options:
  - text: "`-Wsign-compare` is enabled by `-Wextra`, not by `-Wall`, so only the build that passed `-Wextra` reports it."
    correct: true
    why: The sign-compare warning is in the `-Wextra` set, and `-Wall` does not turn it on for C.
  - text: Your compiler is older and lacks the warning.
    why: Both builds use the same compiler, and the flag set differs, not the version.
  - text: "`-Wall` means all warnings, so it should have caught it, and your colleague's build is wrong."
    why: Despite the name, `-Wall` is a chosen common set, not every warning, and `-Wextra` adds more.
  - text: The file must be compiled twice for `-Wall` to take effect.
    why: Flags take effect in one compile, and the sets differ in what they enable.
explain: "`-Wall` is a common set, and `-Wextra` adds more, including `-Wsign-compare`. Neither turns on every warning."
```

```quiz
id: trace-werror
question: "A file builds with `-Wall -Wextra` but prints one warning, and you now add `-Werror`. What happens to the build?"
options:
  - text: "The build fails, because `-Werror` turns the warning into an error, and the compiler stops with a non-zero status."
    correct: true
    why: "`-Werror` promotes every warning to an error, so a build that only warned now fails and produces no object."
  - text: "The build still succeeds, because `-Werror` only affects new warnings, not existing ones."
    why: "`-Werror` promotes all warnings in the build, existing ones included."
  - text: "The warning is silenced and the build succeeds."
    why: "`-Werror` does not silence warnings, which is what `-Wno-` does. It makes them fatal."
  - text: "Only a style warning is promoted, and correctness warnings stay warnings."
    why: "`-Werror` makes no such distinction, and every warning becomes an error unless excluded with `-Wno-error=`."
explain: "`-Werror` promotes all warnings to errors, so a build that warned now fails. That failure is the enforcement."
```

## Enforce the two policies

```task
id: format-file
title: Format a file to the project style
goal: |
  `~/lab/testing-and-quality/format` has a `.clang-format` style file and a `checksum.c` written
  with no regard for layout. Reformat `checksum.c` in place so it matches the project style. The
  check runs `clang-format --dry-run --Werror` on the file and passes only when it is already
  formatted.
hints:
  - "`clang-format -i FILE` rewrites the file in place using the `.clang-format` in its directory."
  - "The check is `clang-format --dry-run --Werror checksum.c`, which exits 0 only when nothing needs changing."
folder: /home/learner/lab/testing-and-quality/format
setup: |
  mkdir -p /home/learner/lab/testing-and-quality/format
  cd /home/learner/lab/testing-and-quality/format
  [ -f .clang-format ] || cat > .clang-format <<'C'
  BasedOnStyle: LLVM
  IndentWidth: 4
  ColumnLimit: 90
  C
  [ -f checksum.c ] || cat > checksum.c <<'C'
  #include <stddef.h>
  int checksum(const unsigned char*data,size_t n){
  int s=0;
    for(size_t i=0;i<n;i++){s+=data[i];}
      return s&0xff;}
  C
checks:
  - name: checksum.c is already formatted to the project style
    run: clang-format --dry-run --Werror /home/learner/lab/testing-and-quality/format/checksum.c
    exit: 0
solution: |
  cd /home/learner/lab/testing-and-quality/format
  clang-format -i checksum.c
```

```task
id: warning-clean
title: Make a build warning-clean
goal: |
  `~/lab/testing-and-quality/warnings` has a `main.c` that sums an array with an `int` loop counter
  compared against a `size_t`. Under the grader's `-Wall -Wextra`, that is a `-Wsign-compare`
  warning, so `cy-build` reports the flag instead of `ok`.

  Fix the comparison so the build is warning-clean: make both sides unsigned. `cy-build` must print
  `ok`, and the program must still print:

  ```
  114
  ```
hints:
  - "The counter `i` is `int` while `n` is `size_t`, so type the counter `size_t` and the comparison is between like types."
  - "`cy-build` builds with `-Wall -Wextra` and prints the flag of any warning that fires."
folder: /home/learner/lab/testing-and-quality/warnings
setup: |
  mkdir -p /home/learner/lab/testing-and-quality/warnings
  cd /home/learner/lab/testing-and-quality/warnings
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include <stddef.h>

  static long sum(const int *a, size_t n) {
      long total = 0;
      for (int i = 0; i < n; i++)   /* signed i vs unsigned n */
          total += a[i];
      return total;
  }

  int main(void) {
      int lat[] = { 12, 45, 9, 30, 18 };
      printf("%ld\n", sum(lat, sizeof lat / sizeof lat[0]));
      return 0;
  }
  C
checks:
  - name: the build is clean under -Wall -Wextra
    run: cy-build /home/learner/lab/testing-and-quality/warnings
    expect: ok
solution: |
  cd /home/learner/lab/testing-and-quality/warnings
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stddef.h>

  static long sum(const int *a, size_t n) {
      long total = 0;
      for (size_t i = 0; i < n; i++)
          total += a[i];
      return total;
  }

  int main(void) {
      int lat[] = { 12, 45, 9, 30, 18 };
      printf("%ld\n", sum(lat, sizeof lat / sizeof lat[0]));
      return 0;
  }
  C
  cy-build .
  cy-run .
```

````mistakes
`-Werror` everywhere, in every build, is a trap of its own. A new compiler version adds new
warnings, and a `-Werror` build that compiled last year suddenly fails on code you did not touch.
The usual policy is to enable `-Werror` in CI, where the compiler version is pinned, and leave it
off for local development, or to scope it and promote only the warnings you have decided are not
negotiable. This `mix.c` has both a sign comparison and an unused variable:

```c
#include <stddef.h>
int pick(const int *a, size_t n) {
    int unused = 7;
    for (int i = 0; i < n; i++)
        if (a[i] < 0) return i;
    return -1;
}
```

Only the first is made fatal:

```console
$ gcc -std=c23 -Wall -Wextra -Werror=sign-compare -Wno-error=unused-variable -c mix.c -o /dev/null
mix.c: In function 'pick':
mix.c:4:23: error: comparison of integer expressions of different signedness: 'int' and 'size_t' {aka 'long unsigned int'} [-Werror=sign-compare]
    4 |     for (int i = 0; i < n; i++)
      |                       ^
mix.c:3:9: warning: unused variable 'unused' [-Wunused-variable]
    3 |     int unused = 7;
      |         ^~~~~~
cc1: some warnings being treated as errors
```

The sign comparison is an error while the unused variable stays a warning. Blanket `-Werror` is
a fine default for a project you control end to end, and a scoped set survives a compiler
upgrade.
````
