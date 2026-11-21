---
id: writing-tests
title: Writing tests
summary: "Test a C function with plain `assert`, then build a tiny framework that reports every failure and returns an exit status, and wire it into the build so one command runs it."
minutes: 16
objectives:
  - Write an assert-based test and know why the first failure stops the run
  - Build a tiny framework that keeps going, names each failure, and exits non-zero on any
  - Run the tests from the build so a broken program cannot ship green
sources:
  - title: "cppreference: assert"
    url: https://en.cppreference.com/w/c/error/assert
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "GNU assert and the NDEBUG macro"
    url: https://www.gnu.org/software/libc/manual/html_node/Consistency-Checking.html
    kind: reference
    note: How NDEBUG strips assertions from a release build, and why test code never defines it.
---

C has no test runner built in. There is no `pytest`, no `cargo test` and no annotation that
collects your cases and reports them. A test in C is another program. It calls the code under
test, checks the answers, and signals pass or fail through its *exit status*, the integer a
process returns to whoever started it. That is all a build system or CI needs. This lesson
writes that program in two ways, starting with the one tool the standard already gives you.

The code under test, used through the whole module, is a function that turns a port string
into a number. It has to accept `"0"` through `"65535"` and reject everything else, such as an
empty string, a non-digit or a value above the range. Its header is `parse_port.h`:

```c
#ifndef PARSE_PORT_H
#define PARSE_PORT_H
int parse_port(const char *s);   /* 0..65535, or -1 if s is not a valid port */
#endif
```

The function itself is in `parse_port.c`:

```c
#include "parse_port.h"

int parse_port(const char *s) {
    if (s == nullptr || *s == '\0')
        return -1;
    long v = 0;
    for (const char *p = s; *p; p++) {
        if (*p < '0' || *p > '9')
            return -1;
        v = v * 10 + (*p - '0');
        if (v > 65535)
            return -1;
    }
    return (int)v;
}
```

## Testing with assert

`assert(expr)`, from `<assert.h>`, does nothing when `expr` is true and aborts the program
with a message when it is false. A test is a `main` full of assertions, here in
`test_assert.c`:

```c
#include <assert.h>
#include "parse_port.h"

int main(void) {
    assert(parse_port("8080") == 8080);
    assert(parse_port("0") == 0);
    assert(parse_port("65535") == 65535);
    assert(parse_port("") == -1);
    assert(parse_port("99999") == -1);
    assert(parse_port("80a") == -1);
    return 0;
}
```

When every assertion holds, the program prints nothing and exits 0, so silence means
success:

```console
$ gcc -std=c23 -Wall -Wextra parse_port.c test_assert.c -o test_assert
$ ./test_assert
$ echo $?
0
```

Break one expectation, here in a copy, `test_assert_bad.c`, whose line 9 wrongly expects
`parse_port("99999") == 99999`, and `assert` aborts at the first failure, naming the file, the
line and the expression that was false:

```console
$ gcc -std=c23 -Wall -Wextra parse_port.c test_assert_bad.c -o test_assert_bad
$ ./test_assert_bad
test_assert_bad: test_assert_bad.c:9: main: Assertion `parse_port("99999") == 99999' failed.
$ echo $?
134
```

The checks on lines 5 to 8 passed silently first. `assert` calls `abort`, so the shell reports
the abort, and the exit status is 134, which is 128 plus 6, the number of `SIGABRT`. `assert`
is simple and costs nothing to start with, but it has two sharp edges. It stops at the first
failure, so you fix one bug, rebuild and discover the next, one rebuild at a time. And a
release build compiled with `-DNDEBUG` removes every `assert` entirely, so test code must
never define `NDEBUG`.

## A tiny framework

A better test keeps going. It runs every check, reports each failure with its location, and
then tells the build whether anything failed. That takes a header of a dozen or so lines,
`t.h`. Nothing here is special to this course, and you are writing the runner this module
teaches you to write:

```c
#ifndef T_H
#define T_H
#include <stdio.h>

static int t_checks = 0;
static int t_failed = 0;

/* record one check; on failure print where and what, but keep going */
#define CHECK(cond)                                                     \
    do {                                                                \
        t_checks++;                                                     \
        if (!(cond)) {                                                  \
            t_failed++;                                                 \
            printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);      \
        }                                                               \
    } while (0)

/* print the tally and turn it into an exit status: 0 means every check passed */
#define SUMMARY()                                                       \
    (printf("%d checks, %d failed\n", t_checks, t_failed), t_failed ? 1 : 0)

#endif
```

Two tricks from [[the-preprocessor]] carry the whole design. The *stringizing* operator `#`
turns `#cond` into the text of the condition, so a failure prints the exact expression. The
predefined macros `__FILE__` and `__LINE__` expand to where the `CHECK` sits, so the message
points at the failing line. Wrapping the body in `do { ... } while (0)` makes the macro a
single statement that behaves correctly under an `if` without braces. `SUMMARY` uses the comma
operator to print the tally and then yield 1 or 0.

The test that uses it, `test_port.c`, reads the same as before, but returns the summary as its
status:

```c
#include "t.h"
#include "parse_port.h"

int main(void) {
    CHECK(parse_port("8080") == 8080);
    CHECK(parse_port("0") == 0);
    CHECK(parse_port("65535") == 65535);
    CHECK(parse_port("") == -1);
    CHECK(parse_port("99999") == -1);
    CHECK(parse_port("80a") == -1);
    return SUMMARY();
}
```

```console
$ gcc -std=c23 -Wall -Wextra parse_port.c test_port.c -o test_port
$ ./test_port
6 checks, 0 failed
$ echo $?
0
```

Now plant a bug. Suppose `parse_port` forgets the `65535` ceiling and accepts `"99999"`. Every
check still runs, and the one that catches the bug prints its line while the status turns
non-zero:

```console
$ ./test_port
FAIL test_port.c:9  parse_port("99999") == -1
6 checks, 1 failed
$ echo $?
1
```

One run gives one report, with the exact failing case named. The non-zero status is the part
a machine reads.

## Running tests from the build

A test nobody runs goes stale. The fix is to make the build run it, so that `make check` both
compiles the test and executes it, and stops as soon as the status is non-zero. This
`Makefile` uses Make from [[build-systems]]:

```makefile
CFLAGS = -std=c23 -Wall -Wextra -g

test_port: parse_port.c test_port.c t.h parse_port.h
	$(CC) $(CFLAGS) parse_port.c test_port.c -o $@

check: test_port
	./test_port

.PHONY: check
```

```console
$ make check
cc -std=c23 -Wall -Wextra -g parse_port.c test_port.c -o test_port
./test_port
6 checks, 0 failed
```

The rule uses `$(CC)`, which Make sets to `cc` by default, the system's name for its C
compiler, GCC here. Because `./test_port` returns 0, `make` reports success. Had a check
failed, the non-zero status would stop `make` with an error, and CI would mark the build red.
The exit status is the contract. Your `main` returns it, the framework computes it, and the
build believes it.

```quiz
id: assert-ndebug
question: You compile your assert-based tests with `gcc -DNDEBUG -O2 test.c`. What happens to the checks?
options:
  - text: Every `assert` is removed by the preprocessor, so the test program checks nothing and exits 0.
    correct: true
    why: NDEBUG makes `assert` expand to nothing, so the conditions are never evaluated, and the run passes without testing anything.
  - text: The asserts still run, because `-DNDEBUG` only affects release code, not tests.
    why: NDEBUG affects any translation unit it is defined in, including this test, and `assert` does nothing there.
  - text: The compiler refuses to build, because `NDEBUG` conflicts with `<assert.h>`.
    why: It builds fine, and that is the danger. The asserts silently vanish.
  - text: Each failing assert prints a warning instead of aborting.
    why: With NDEBUG there is no assert left to print anything.
explain: NDEBUG strips assertions. A test that defines it passes no matter what, so test builds must leave NDEBUG undefined.
```

```quiz
id: trace-summary
question: "`parse_port` has a bug: it returns `0` for `\"99999\"` instead of `-1`. The six-check `test_port` above runs. What does it print and what is its exit status?"
options:
  - text: "It prints `FAIL test_port.c:9  parse_port(\"99999\") == -1` then `6 checks, 1 failed`, and exits 1."
    correct: true
    why: Only the overflow check fails. The framework keeps going, names that line, and SUMMARY returns 1 because one check failed.
  - text: "It prints the `FAIL` line and exits immediately with status 1, skipping the remaining checks."
    why: That is `assert`'s behaviour. This framework records the failure and continues to the summary.
  - text: "It prints `6 checks, 0 failed` and exits 0, because `0` is a falsy value the check accepts."
    why: The check compares against `-1`, and `0 == -1` is false, so it fails and is counted.
  - text: "It aborts with `Aborted (core dumped)`."
    why: Nothing calls `abort` here. The framework returns a status instead of aborting.
explain: The framework runs all six checks, prints the one failure with its line, tallies `1 failed`, and SUMMARY turns that into exit status 1.
```

## Prove your function passes its tests

```task
id: parse-port
title: Implement parse_port so its tests pass
goal: |
  `~/lab/testing-and-quality/port` has `parse_port.h`, a `main.c` that prints
  `parse_port("8080")`, and a stub `parse_port.c` that always returns `0`. Implement
  `parse_port` in `parse_port.c` so it returns the port number for `"0"` through `"65535"`
  and `-1` for anything else, meaning an empty string, a non-digit or a value above 65535.

  Write your own checks as you go, the way this lesson did. The program must print:

  ```
  8080
  ```

  One check runs it with `cy-run`, and the other links `parse_port.c` against a hidden test
  with `cy-test`.
hints:
  - "Reject `nullptr` and the empty string first, then walk the digits building the value."
  - "Catch overflow while you build: once the running value passes 65535, return -1 instead of waiting for the whole string."
folder: /home/learner/lab/testing-and-quality/port
setup: |
  mkdir -p /home/learner/lab/testing-and-quality/port
  cd /home/learner/lab/testing-and-quality/port
  [ -f parse_port.h ] || cat > parse_port.h <<'C'
  #ifndef PARSE_PORT_H
  #define PARSE_PORT_H
  int parse_port(const char *s);   /* 0..65535, or -1 if s is not a valid port */
  #endif
  C
  [ -f parse_port.c ] || cat > parse_port.c <<'C'
  #include "parse_port.h"

  int parse_port(const char *s) {
      (void)s;
      return 0;   /* TODO: parse s, or return -1 if it is not a valid port */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "parse_port.h"

  int main(void) {
      printf("%d\n", parse_port("8080"));
      return 0;
  }
  C
checks:
  - name: the program parses the sample port
    run: cy-run /home/learner/lab/testing-and-quality/port
    expect: "8080"
  - name: parse_port accepts valid ports and rejects the rest
    run: |
      cy-test /home/learner/lab/testing-and-quality/port <<'C'
      #include <cy/assert.h>
      #include "parse_port.h"

      CY_TEST(accepts) {
          CY_ASSERT_EQ(parse_port("8080"), 8080);
          CY_ASSERT_EQ(parse_port("0"), 0);
          CY_ASSERT_EQ(parse_port("65535"), 65535);
      }
      CY_TEST(rejects) {
          CY_ASSERT_EQ(parse_port(""), -1);
          CY_ASSERT_EQ(parse_port("99999"), -1);
          CY_ASSERT_EQ(parse_port("80a"), -1);
          CY_ASSERT_EQ(parse_port(nullptr), -1);
      }
      C
    expect: ok
solution: |
  cd /home/learner/lab/testing-and-quality/port
  cat > parse_port.c <<'C'
  #include "parse_port.h"

  int parse_port(const char *s) {
      if (s == nullptr || *s == '\0')
          return -1;
      long v = 0;
      for (const char *p = s; *p; p++) {
          if (*p < '0' || *p > '9')
              return -1;
          v = v * 10 + (*p - '0');
          if (v > 65535)
              return -1;
      }
      return (int)v;
  }
  C
  cy-run .
```

````mistakes
A test that asserts nothing passes forever. A common way to get there is an assignment where
you meant a comparison. This `test_eq.c` has one `=` on line 9 where it needs two:

```c
#include "t.h"
#include "parse_port.h"

int main(void) {
    CHECK(parse_port("8080") == 8080);
    CHECK(parse_port("0") == 0);
    CHECK(parse_port("65535") == 65535);
    CHECK(parse_port("") == -1);
    CHECK(parse_port("80a") = -1);
    return SUMMARY();
}
```

Here the left side is a function's return value, not something you can assign to, so the
compiler rejects it and points through the macro that expanded it:

```console
$ gcc -std=c23 -Wall -Wextra test_eq.c parse_port.c -o test_eq
In file included from test_eq.c:1:
test_eq.c: In function 'main':
test_eq.c:9:29: error: lvalue required as left operand of assignment
    9 |     CHECK(parse_port("80a") = -1);
      |                             ^
t.h:12:15: note: in definition of macro 'CHECK'
   12 |         if (!(cond)) {                                                  \
      |               ^~~~
```

The first line is GCC naming the header that holds the macro. A comparison against a variable
is worse, because `CHECK(port = -1)` compiles, assigns, and is always true.

The other silent pass is a check that cannot fail, such as
`CHECK(parse_port("8080") == parse_port("8080"))`, which compares the function with itself. A
test is worth running only if a wrong implementation would make it fail, so always confirm a
new test by breaking the code once and watching it go red.
````
