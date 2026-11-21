---
id: test-doubles
title: Test doubles
summary: "Replace a real dependency with a fake so a test controls it: inject the dependency as a function pointer, or substitute it at link time through a link seam."
minutes: 18
objectives:
  - Inject a dependency as a function pointer and drive it from a test
  - Substitute a dependency at link time by leaving its real definition out of the link
  - Explain why linking both the real and the fake definition is a multiple-definition error
sources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: pointers to functions"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "ld(1): the GNU linker"
    url: https://man7.org/linux/man-pages/man1/ld.1.html
resources:
  - title: "Working Effectively with Legacy Code: seams"
    url: https://www.oreilly.com/library/view/working-effectively-with/0131177052/
    kind: book
    note: Michael Feathers' definition of a seam, the place where you can change behaviour without editing the code.
---

Some code cannot be tested as written, because it reaches for something a test has no business
touching, such as the wall clock, the network, a file or a random source. Each run would give a
different answer, so there is nothing to assert against. A *test double* is a stand-in you put
in that dependency's place, one that behaves exactly as the test needs. C gives you two clean
ways to swap it in, and neither needs a framework. The place where you make the swap is called a
*seam*, a point where you can change what the code calls without editing the code itself.

## A seam you pass in: the function pointer

The most direct seam is a parameter. If a function takes its dependency as a *function
pointer*, a variable holding the address of a function, from [[pointers]], the caller decides
what it calls. Here a retry loop takes its transport as a pointer, so production passes the
real sender and a test passes a fake. The header is `retry.h`:

```c
#ifndef RETRY_H
#define RETRY_H
/* a transport: returns 0 on success, nonzero on failure */
typedef int (*send_fn)(const char *msg);
/* try send up to max_tries times; return the try that succeeded, or -1 */
int send_with_retry(send_fn send, const char *msg, int max_tries);
#endif
```

The loop is in `retry.c`:

```c
#include "retry.h"

int send_with_retry(send_fn send, const char *msg, int max_tries) {
    for (int tries = 1; tries <= max_tries; tries++)
        if (send(msg) == 0) return tries;
    return -1;
}
```

The real transport talks to the network, which a test must not do. The fake is a plain function
with the same signature, plus a little state so that the test can script its behaviour, failing
a set number of times, then succeeding, and counting how often it was called. Here it is in
`test_retry.c`:

```c
#include "t.h"
#include "retry.h"

static int fail_first = 0;   /* how many initial calls the fake fails */
static int calls = 0;

static int fake_send(const char *msg) {
    (void)msg;
    calls++;
    return calls <= fail_first ? 1 : 0;   /* fail, then succeed */
}

int main(void) {
    fail_first = 2; calls = 0;
    CHECK(send_with_retry(fake_send, "sync", 5) == 3);
    CHECK(calls == 3);

    fail_first = 10; calls = 0;
    CHECK(send_with_retry(fake_send, "sync", 4) == -1);
    CHECK(calls == 4);
    return SUMMARY();
}
```

With the fake, the test can assert two things the real transport never could, that a send
succeeding on the third attempt returns `3`, and that giving up after `max_tries` failures
happens after exactly that many calls. The small framework `t.h` is the one from the previous
lesson:

```console
$ gcc -std=c23 -Wall -Wextra retry.c test_retry.c -o test_retry
$ ./test_retry
4 checks, 0 failed
```

This is dependency injection, and it is the seam to prefer. It is explicit in the signature,
and the substitution is only an argument, chosen by the caller with no linker tricks.

## A seam at the linker: the link seam

Sometimes the dependency is not a parameter but a plain function the code calls by name, and
you cannot, or do not want to, change the signature. A *link seam* substitutes it at link time.
The trick relies on how C builds a program. Each `.c` becomes an object file, and the linker
resolves a call like `now()` to whatever object defines that symbol. Leave the real definition
out of the link, provide your own, and the call binds to yours.

The production clock lives in its own translation unit, so it can be left out. Its header is
`clock.h`:

```c
#ifndef CLOCK_H
#define CLOCK_H
long now(void);   /* seconds since the epoch */
#endif
```

The real clock is in `clock.c`:

```c
#include "clock.h"
#include <time.h>
long now(void) { return (long)time(nullptr); }
```

The code under test stamps an event with the current time. Its header is `stamp.h`:

```c
#include <stddef.h>
int stamp_event(char *buf, size_t cap, const char *event);
```

It calls `now()` by name, in `stamp.c`:

```c
#include "stamp.h"
#include "clock.h"
#include <stdio.h>
int stamp_event(char *buf, size_t cap, const char *event) {
    return snprintf(buf, cap, "%ld %s", now(), event);
}
```

A small program, `app.c`, uses it:

```c
#include <stdio.h>
#include "stamp.h"

int main(void) {
    char buf[64];
    stamp_event(buf, sizeof buf, "login");
    printf("%s\n", buf);
    return 0;
}
```

Built for real, with `clock.c` in the link, it prints whatever the clock reads right now, which
differs every second and so cannot be asserted against:

```console
$ gcc -std=c23 -Wall -Wextra stamp.c clock.c app.c -o app
$ ./app
1794840619 login
```

The test, `test_stamp.c`, defines its own `now()`, returning a fixed value, and links `stamp.c`
without `clock.c`. The linker needs exactly one `now`, finds the fake, and binds `stamp_event`
to it:

```c
#include "t.h"
#include "stamp.h"
#include "clock.h"
#include <string.h>

/* the fake clock: the test defines now() itself, so no real time is linked in */
long now(void) { return 1700000000; }

int main(void) {
    char buf[64];
    int n = stamp_event(buf, sizeof buf, "login");
    CHECK(n == 16);
    CHECK(strcmp(buf, "1700000000 login") == 0);
    return SUMMARY();
}
```

```console
$ gcc -std=c23 -Wall -Wextra stamp.c test_stamp.c -o test_stamp
$ ./test_stamp
2 checks, 0 failed
```

With the clock fixed, the output is fixed, so the test can assert the exact string. The seam
is the decision of which objects to link.

## Why you link one and not both

The link seam works only because you leave `clock.c` out. Link both the real `now` and the
fake, and the program has two definitions of one external name, which breaks the
one-definition rule from [[program-structure-and-linkage]]:

```console
$ gcc -std=c23 -Wall -Wextra -c stamp.c clock.c test_stamp.c
$ gcc stamp.o clock.o test_stamp.o -o test_both
/usr/bin/x86_64-linux-gnu-ld.bfd: test_stamp.o: in function `now':
test_stamp.c:(.text+0x0): multiple definition of `now'; clock.o:clock.c:(.text+0x0): first defined here
collect2: error: ld returned 1 exit status
```

The linker is not confused but correct, because a program may define each external symbol
once. A link seam is the deliberate choice to supply that one definition from the test. This
also explains why the course's `cy-test` grader links every source except `main.c`, together
with its own test file. If a test defines a function the project already defines, you get this
error, and the fix is a function-pointer seam instead.

```quiz
id: which-seam
question: You must test a function that calls `rand()` by name, and you cannot change its signature. Which seam fits, and how?
options:
  - text: "A link seam, where you define your own `rand` in the test, so the call binds to yours instead of the C library's."
    correct: true
    why: The dependency is a named call, not a parameter, so you substitute it at link time with a deterministic definition. The linker binds the call to your `rand`, and the C library's version goes unused.
  - text: "A function-pointer seam, passing `rand` as an argument."
    why: That needs the signature changed to accept a pointer, which the question rules out.
  - text: Recompile with `-DRAND=myrand` to rename the call.
    why: There is no such macro, and editing the call is exactly what a seam avoids.
  - text: It cannot be tested without rewriting the function.
    why: A link seam tests it unchanged by substituting `rand` at link time.
explain: "When the dependency is a call by name and the signature is fixed, a link seam substitutes it. Define the fake and leave the real definition out of the link."
```

```quiz
id: trace-double-link
question: "You compile `stamp.c`, `clock.c` and `test_stamp.c` (which defines its own `now`) to objects, then run `gcc stamp.o clock.o test_stamp.o -o t`. What happens?"
options:
  - text: "The link fails with `multiple definition of 'now'`, because both `clock.o` and `test_stamp.o` define the external symbol `now`."
    correct: true
    why: Two objects define the same external name, so the linker reports a multiple definition and stops.
  - text: "It links, and the fake `now` in `test_stamp.o` wins because it comes last on the line."
    why: The linker does not pick a winner among object files, and two definitions of an external name are a hard error.
  - text: "It links, and the real `now` from `clock.o` wins because it comes first."
    why: Order does not resolve a duplicate external definition, and it is an error either way.
  - text: "A compile error in `test_stamp.c` for redefining `now`."
    why: Each file compiles alone, and the collision is between objects, so it appears at link time.
explain: A link seam requires leaving the real definition out. Linking both `clock.o` and the test's fake gives two definitions of `now`, a link error.
```

## Inject a dependency and test it

```task
id: retry-double
title: Implement send_with_retry and drive it with a fake
goal: |
  `~/lab/testing-and-quality/retry` has `retry.h`, a `main.c` that sends once through a transport
  that always succeeds, and a stub `retry.c` that always returns `-1`. Implement
  `send_with_retry` in `retry.c`. It calls `send(msg)` up to `max_tries` times and returns the
  number of the attempt that first succeeded, where `send` returned `0`, or `-1` if all attempts
  failed.

  With a transport that succeeds immediately, `main.c` prints:

  ```
  1
  ```

  One check runs it with `cy-run`, and the other uses `cy-test` to link `retry.c` against a
  hidden test that injects a fake transport.
hints:
  - "Number the attempts from 1. Return `tries` the first time `send(msg) == 0`."
  - "If the loop finishes without a success, every attempt failed, so return -1."
folder: /home/learner/lab/testing-and-quality/retry
setup: |
  mkdir -p /home/learner/lab/testing-and-quality/retry
  cd /home/learner/lab/testing-and-quality/retry
  [ -f retry.h ] || cat > retry.h <<'C'
  #ifndef RETRY_H
  #define RETRY_H
  /* a transport: returns 0 on success, nonzero on failure */
  typedef int (*send_fn)(const char *msg);
  /* try send up to max_tries times; return the try that succeeded, or -1 */
  int send_with_retry(send_fn send, const char *msg, int max_tries);
  #endif
  C
  [ -f retry.c ] || cat > retry.c <<'C'
  #include "retry.h"

  int send_with_retry(send_fn send, const char *msg, int max_tries) {
      (void)send; (void)msg; (void)max_tries;
      return -1;   /* TODO: call send up to max_tries times */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "retry.h"

  static int always_ok(const char *msg) { (void)msg; return 0; }

  int main(void) {
      printf("%d\n", send_with_retry(always_ok, "sync", 3));
      return 0;
  }
  C
checks:
  - name: a transport that succeeds at once returns attempt 1
    run: cy-run /home/learner/lab/testing-and-quality/retry
    expect: "1"
  - name: send_with_retry retries and gives up correctly under a fake
    run: |
      cy-test /home/learner/lab/testing-and-quality/retry <<'C'
      #include <cy/assert.h>
      #include "retry.h"

      static int fail_first, calls;
      static int fake(const char *m) { (void)m; calls++; return calls <= fail_first ? 1 : 0; }

      CY_TEST(succeeds_after_two_failures) {
          fail_first = 2; calls = 0;
          CY_ASSERT_EQ(send_with_retry(fake, "x", 5), 3);
          CY_ASSERT_EQ(calls, 3);
      }
      CY_TEST(gives_up_after_max_tries) {
          fail_first = 9; calls = 0;
          CY_ASSERT_EQ(send_with_retry(fake, "x", 4), -1);
          CY_ASSERT_EQ(calls, 4);
      }
      C
    expect: ok
solution: |
  cd /home/learner/lab/testing-and-quality/retry
  cat > retry.c <<'C'
  #include "retry.h"

  int send_with_retry(send_fn send, const char *msg, int max_tries) {
      for (int tries = 1; tries <= max_tries; tries++)
          if (send(msg) == 0) return tries;
      return -1;
  }
  C
  cy-run .
```

````mistakes
A fake that keeps state across tests, like the `calls` counter, lies if you forget to reset it.
Run a second case without zeroing `calls` and it carries the previous count:

```c
CY_TEST(a) { fail_first = 2; calls = 0; /* ... leaves calls at 3 */ }
CY_TEST(b) { /* forgot to reset */ CY_ASSERT_EQ(calls, 0); }   // sees 3, not 0
```

The failure reads like the code under test is wrong when the fake is:

```console
$ cy-test .
FAIL cy_grade_test.c:11 calls == 0, got 3 vs 0
```

Reset every piece of a fake's state at the start of each case. Do not rely on the order cases
run in, so that each one sets up the world it needs.
````
