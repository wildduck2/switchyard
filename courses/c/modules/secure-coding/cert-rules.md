---
id: cert-rules
title: "The CERT C rules that matter"
summary: "The SEI CERT C standard is a numbered catalog of the mistakes that become vulnerabilities. Learn to read a rule ID, and the handful of rules, each with the compiler flag or analyzer that catches it, that prevent most of them."
minutes: 20
objectives:
  - "Read a CERT rule ID and say what area and kind of rule it is"
  - "Replace atoi with a checked strtol conversion (ERR34-C)"
  - "Name the warning or analyzer that catches an unchecked NULL, a narrowing conversion and a bad format string"
sources:
  - title: "SEI CERT C Coding Standard"
    url: https://wiki.sei.cmu.edu/confluence/display/c/SEI+CERT+C+Coding+Standard
  - title: "GCC: Options to request or suppress warnings"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "strtol(3)"
    url: https://man7.org/linux/man-pages/man3/strtol.3.html
resources:
  - title: "SEI CERT C: ERR34-C, detect errors when converting a string to a number"
    url: https://wiki.sei.cmu.edu/confluence/display/c/ERR34-C.+Detect+errors+when+converting+a+string+to+a+number
    kind: reference
    note: The rule this lesson's task is built on, with the compliant strtol pattern.
  - title: "SEI CERT C: EXP34-C, do not dereference null pointers"
    url: https://wiki.sei.cmu.edu/confluence/display/c/EXP34-C.+Do+not+dereference+null+pointers
    kind: reference
    note: Why an unchecked fopen or malloc is a security bug and not only a crash.
---

A program that reads a network packet, a config file or a command line is handed bytes
by someone you do not control. Most of the memory-safety bugs in C, the ones behind
decades of security advisories, are the same two dozen mistakes made over and over,
trusting a length, ignoring a return value, converting a number without looking. The
*SEI CERT C Coding Standard* is the catalog of those mistakes. Each entry names one
mistake, shows a noncompliant example, shows a compliant fix, and says how bad it is.
This module is about prevention: you will see each bug, then the fix, then the flag
that would have caught it.

## Reading a rule ID

Every CERT rule has an ID like `ERR34-C`. It has three parts:

```text
 ERR 34 -C
  |   |  |
  |   |  +-- the language: C
  |   +----- a number: 30 and up is a rule, 00 to 29 is a recommendation
  +--------- the area: ERRor handling
```

The area is a three-letter code for a topic. A *rule*, numbered 30 and up, is something a
conforming program must follow, and breaking it is a defect. A *recommendation*, below 30,
is good practice with no hard line. This lesson uses rules only. These are the ones
that pay for themselves first:

| Rule | In plain words | What catches it |
| --- | --- | --- |
| `INT30-C`, `INT32-C` | Do not let unsigned or signed arithmetic wrap or overflow | `ckd_add`, UBSan, `-fsanitize=unsigned-integer-overflow` on Clang |
| `INT31-C` | Do not convert to a type that loses the value | `-Wconversion` |
| `MEM35-C` | Allocate enough memory for the object | `ckd_mul`, `calloc`, ASan |
| `ARR30-C`, `STR31-C` | Do not index or copy past the end | ASan, `_FORTIFY_SOURCE`, `-Wstringop-overflow` |
| `MEM30-C` | Do not read or write freed memory | ASan, Valgrind |
| `EXP34-C`, `ERR33-C` | Do not dereference NULL, and check what the library returns | `-fanalyzer`, `clang --analyze` |
| `ERR34-C` | Detect errors when converting a string to a number | code review, and never `atoi` |
| `FIO30-C` | Keep user input out of format strings | `-Wformat-security` |
| `FIO45-C` | Avoid time-of-check to time-of-use races on files | open once, then `fstat` the descriptor |

The later lessons in this module take the rows with their own names one at a time. The
rest of this lesson shows the three cheapest to meet: a number parsed without
checking, a return value ignored, and a value narrowed in silence.

## ERR34-C: atoi cannot fail loudly

You are reading a port number from the command line. `atoi` looks like the obvious
tool, and it hides every failure:

```c
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc < 2) return 1;
    int port = atoi(argv[1]);
    printf("port = %d\n", port);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ for a in 8080 abc 99999999999 80x ""; do echo "arg=[$a]"; ./prog "$a"; done
arg=[8080]
port = 8080
arg=[abc]
port = 0
arg=[99999999999]
port = 1215752191
arg=[80x]
port = 80
arg=[]
port = 0
```

The compiler is silent, and three of these five answers are wrong. `abc` and the empty
string both give `0`, the same as a real `0`. `80x` gives `80`, quietly dropping the
`x`. `99999999999` does not fit in an `int`, so the value is whatever wrapped, and
`atoi` on an out-of-range number is undefined behavior anyway. There is no way for the
caller to tell success from failure. `strtol` reports both. It stores where it stopped
in an `end` pointer, and sets `errno`, the library's per-thread error code from
`<errno.h>`, when the number is out of range:

```c
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>

/* ERR34-C: strtol reports failure through errno and endptr, atoi cannot */
static int parse_port(const char *s) {
    char *end;
    errno = 0;
    long v = strtol(s, &end, 10);
    if (errno != 0 || end == s || *end != '\0') return -1;
    if (v < 1 || v > 65535) return -1;
    return (int)v;
}

int main(int argc, char **argv) {
    if (argc < 2) return 1;
    printf("port = %d\n", parse_port(argv[1]));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ for a in 8080 abc 99999999999 80x ""; do echo "arg=[$a]"; ./prog "$a"; done
arg=[8080]
port = 8080
arg=[abc]
port = -1
arg=[99999999999]
port = -1
arg=[80x]
port = -1
arg=[]
port = -1
```

Each check does one job. `errno != 0` catches a number too large for a `long`. `end == s`
catches no digits at all (`abc`, the empty string). `*end != '\0'` catches trailing junk
(`80x`). The range test then keeps the `long` inside what a port can be, so the cast
back to `int` loses nothing. You set `errno = 0` first because `strtol` never clears
it, so a stale error from earlier would look like a new one.

## EXP34-C and ERR33-C: the return value you did not read

Many library calls can fail, and the failure arrives as a return value, not an
exception. `fopen` returns NULL, `malloc` returns NULL, `fgets` returns NULL at end of
input. Using the result without looking is a null dereference, EXP34-C, and skipping the
check at all is ERR33-C. The compiler does not mind:

```c
#include <stdio.h>
#include <stdint.h>

int main(void) {
    FILE *f = fopen("/nonexistent/ledger.txt", "r");
    char line[64];
    fgets(line, sizeof line, f);
    printf("first line: %s", line);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
[1]    129794 segmentation fault  ./prog
```

`-Wall -Wextra` built it without a word, and the run died inside `fgets` when it read
through the NULL stream. The last line is zsh reporting the death by `SIGSEGV`. The crash
is the good outcome. A program that dereferences NULL near address zero usually dies, but on some targets and with some
offsets it does not, and a null dereference is a recognized security bug class. Both
compilers have a deeper checker that follows values across statements. GCC's is
`-fanalyzer`, and Clang's is `--analyze`:

```console
$ gcc -std=c23 -Wall -Wextra -fanalyzer -fdiagnostics-path-format=none main.c -o prog 2>&1 | head -8
main.c: In function 'main':
main.c:7:5: warning: use of possibly-NULL 'f' where non-null expected [CWE-690] [-Wanalyzer-possible-null-argument]
    7 |     fgets(line, sizeof line, f);
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~~
In file included from main.c:1:
/usr/include/stdio.h:658:14: note: argument 3 of 'fgets' must be non-null
  658 | extern char *fgets (char *__restrict __s, int __n, FILE *__restrict __stream)
      |              ^~~~~
```

```console
$ clang -std=c23 -Wall -Wextra --analyze main.c
main.c:7:5: warning: Null pointer passed to 3rd parameter expecting 'nonnull' [core.NonNullParamChecker]
    7 |     fgets(line, sizeof line, f);
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~~
main.c:8:5: warning: Opened stream never closed. Potential resource leak [unix.Stream]
    8 |     printf("first line: %s", line);
      |     ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
2 warnings generated.
```

GCC names the NULL path, and `[CWE-690]` is the weakness catalog's number for this class.
Clang finds the same NULL and also a leak, since `f` was never closed. The fix is a
test the compiler cannot skip: `if (!f) { perror("fopen"); return 1; }` before the
first use.

## INT31-C: the narrowing nobody asked for

A length field on the wire is often one byte. Storing a `size_t` length into it with a
plain assignment compiles without a word, because C converts between integer types
implicitly:

```c
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    char msg[301];
    memset(msg, 'A', 300);
    msg[300] = '\0';

    uint8_t wire_len = strlen(msg);
    printf("strlen = %zu, length byte on the wire = %u\n", strlen(msg), wire_len);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
strlen = 300, length byte on the wire = 44
```

A 300-byte message is announced as 44 bytes, and the receiver will read the next 256
bytes as a second message. `-Wall -Wextra` is silent. The flag that catches it is
`-Wconversion`, and the two compilers word it differently:

```console
$ gcc -std=c23 -Wall -Wextra -Wconversion main.c -o prog
main.c: In function 'main':
main.c:10:24: warning: conversion from 'size_t' {aka 'long unsigned int'} to 'uint8_t' {aka 'unsigned char'} may change value [-Wconversion]
   10 |     uint8_t wire_len = strlen(msg);
      |                        ^~~~~~
```

```console
$ clang -std=c23 -Wall -Wextra -Wconversion main.c -o prog
main.c:10:24: warning: implicit conversion loses integer precision: 'unsigned long' to 'uint8_t' (aka 'unsigned char') [-Wimplicit-int-conversion]
   10 |     uint8_t wire_len = strlen(msg);
      |             ~~~~~~~~   ^~~~~~~~~~~
1 warning generated.
```

GCC says "may change value" and names the flag `-Wconversion`. Clang says "loses
integer precision" and files it under `-Wimplicit-int-conversion`, one of the groups
`-Wconversion` turns on. The fix is not a cast. It is a range check first, and then a
cast that is now true. Both compilers stay silent about an explicit cast, which is
why a cast is the tool for saying "I checked", never for making a warning go away.

```tip A flag set to carry into every build
`-Wall -Wextra -Wconversion -Wformat=2 -Wshadow` catches most of this lesson at compile
time, and `-fanalyzer` adds the NULL and leak paths. None of them changes what the
program does, so turn them on in every project and fix the output instead of
silencing it.
```

## Check yourself

```quiz
id: atoi-abc
question: "`int port = atoi(\"abc\");` What is `port`, and does the compiler or the program tell you anything went wrong?"
options:
  - text: "0, and nothing signals the failure."
    correct: true
    why: atoi returns 0 for input with no digits and sets no error indicator the caller can read, so it looks the same as a real 0.
  - text: "-1, and errno is set."
    why: atoi never returns -1 for bad input and does not set errno. strtol is the function that does.
  - text: "It is undefined behavior on any non-numeric input."
    why: Undefined behavior is only promised when the value does not fit, and non-numeric text just yields 0.
  - text: "The program aborts with a conversion error."
    why: C has no conversion exception, and atoi quietly returns 0.
explain: "`atoi` returns 0 for text with no digits and reports nothing, so a caller cannot tell it from a real zero. ERR34-C is why you use `strtol` and read `errno` and `endptr`."
```

```quiz
id: strtol-trace
question: "`char *end; long v = strtol(\"80x\", &end, 10);` What are `v` and `*end`, and is the input accepted?"
options:
  - text: "`v` is 80, `*end` is 'x', so a check of `*end != '\\0'` rejects it."
    correct: true
    why: strtol stops at the first character that is not part of the number and leaves end pointing there, so end shows the trailing junk.
  - text: "`v` is 0 and `*end` is '8', since the whole string is invalid."
    why: strtol converts the leading digits it can, and end points past them, to the 'x'.
  - text: "`v` is 80 and `*end` is '\\0', since strtol ignores trailing text."
    why: end points at the first unconverted character, here 'x', not at the terminator.
  - text: "`v` is undefined, because the string is not a number."
    why: There is no undefined behavior. strtol defines exactly what it returns and where end stops.
explain: "`strtol` converts as many leading digits as it can and leaves `end` at the first unconverted character. Testing `*end` is how a program rejects `80x`."
```

```quiz
id: which-flag
question: "A function stores `strlen(s)` in a `uint8_t` with a plain assignment. Which GCC flag reports it?"
options:
  - text: "`-Wconversion`"
    correct: true
    why: It warns when an implicit conversion may change a value, which a size_t to uint8_t assignment does.
  - text: "`-Wall`"
    why: -Wall does not include -Wconversion, and the example compiles silent under it.
  - text: "`-Wformat-security`"
    why: That flag is about printf-style format strings and has nothing to do with integer conversion.
  - text: "`-fanalyzer`"
    why: The analyzer follows paths such as NULL and leaks, and narrowing is -Wconversion's job.
explain: "Narrowing is reported by `-Wconversion` (Clang files it under `-Wimplicit-int-conversion`). Neither is part of `-Wall -Wextra`."
```

## Fix a port parser

```task
id: checked-port
title: Parse a port without atoi
goal: |
  In `~/lab/secure-coding/port`, `parse_port()` in `port.c` uses `atoi`, so it accepts
  `abc` as port 0 and `80x` as port 80. Rewrite it with `strtol` so it returns the port
  for a whole-string decimal number from 1 to 65535, and `-1` for anything else:
  no digits, trailing characters, a value out of range for a `long`, zero, or above
  65535.
hints:
  - "Set `errno = 0` before the call, and pass the address of a `char *end` as the second argument."
  - "Reject when `errno != 0`, when `end == s` (no digits), or when `*end != '\\0'` (trailing junk)."
  - "Only after those checks, compare the `long` against 1 and 65535 and cast to `int` to return it."
folder: /home/learner/lab/secure-coding/port
setup: |
  mkdir -p /home/learner/lab/secure-coding/port
  cd /home/learner/lab/secure-coding/port
  [ -f port.h ] || cat > port.h <<'H'
  int parse_port(const char *s);
  H
  [ -f port.c ] || cat > port.c <<'C'
  #include <stdlib.h>
  #include "port.h"

  int parse_port(const char *s) {
      return atoi(s);   /* TODO: strtol, and -1 for any bad input */
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "port.h"

  int main(int argc, char **argv) {
      if (argc < 2) return 1;
      printf("port = %d\n", parse_port(argv[1]));
      return 0;
  }
  M
checks:
  - name: valid ports are returned and every bad input gives -1
    run: |
      cy-test /home/learner/lab/secure-coding/port <<'T'
      #include <cy/assert.h>
      #include "port.h"
      CY_TEST(valid) {
          CY_ASSERT_EQ(parse_port("8080"), 8080);
          CY_ASSERT_EQ(parse_port("1"), 1);
          CY_ASSERT_EQ(parse_port("65535"), 65535);
      }
      CY_TEST(no_digits) {
          CY_ASSERT_EQ(parse_port("abc"), -1);
          CY_ASSERT_EQ(parse_port(""), -1);
      }
      CY_TEST(trailing_junk) {
          CY_ASSERT_EQ(parse_port("80x"), -1);
          CY_ASSERT_EQ(parse_port("80 "), -1);
      }
      CY_TEST(range) {
          CY_ASSERT_EQ(parse_port("0"), -1);
          CY_ASSERT_EQ(parse_port("-5"), -1);
          CY_ASSERT_EQ(parse_port("65536"), -1);
          CY_ASSERT_EQ(parse_port("99999999999999999999"), -1);
      }
      T
    expect: ok
  - name: atoi is gone from the source
    run: grep -c 'atoi' /home/learner/lab/secure-coding/port/port.c || true
    expect: "0"
solution: |
  cd /home/learner/lab/secure-coding/port
  cat > port.c <<'C'
  #include <errno.h>
  #include <stdlib.h>
  #include "port.h"

  int parse_port(const char *s) {
      char *end;
      errno = 0;
      long v = strtol(s, &end, 10);
      if (errno != 0 || end == s || *end != '\0') return -1;
      if (v < 1 || v > 65535) return -1;
      return (int)v;
  }
  C
  cy-run . 8080
```

````mistakes
Fixing the conversion warning with a cast and no check. Take this `main.c`, which reads a
port from its first argument:

```c
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char *argv[]) {
    if (argc < 2) return 1;
    int port = strtol(argv[1], nullptr, 10);
    printf("port = %d\n", port);
    return 0;
}
```

Without a cast, the narrowing of `strtol`'s `long` into an `int` is reported:

```console
$ gcc -std=c23 -Wall -Wextra -Wconversion main.c -o prog
main.c: In function 'main':
main.c:6:16: warning: conversion from 'long int' to 'int' may change value [-Wconversion]
    6 |     int port = strtol(argv[1], nullptr, 10);
      |                ^~~~~~
```

Clang says the same under another name:

```console
$ clang -std=c23 -Wall -Wextra -Wconversion main.c -o c
main.c:6:16: warning: implicit conversion loses integer precision: 'long' to 'int' [-Wshorten-64-to-32]
    6 |     int port = strtol(argv[1], nullptr, 10);
      |         ~~~~   ^~~~~~~~~~~~~~~~~~~~~~~~~~~~
1 warning generated.
```

Writing `int port = (int)strtol(argv[1], nullptr, 10);` makes both go quiet and leaves
the bug:

```console
$ gcc -std=c23 -Wall -Wextra -Wconversion main.c -o prog && ./prog 4294967297
port = 1
```

`4294967297` is `2^32 + 1`, and the cast keeps only the low 32 bits. Passing `nullptr` for `end` also throws away the one thing that tells you
whether the whole string was a number. Check the range first, then cast.
````
