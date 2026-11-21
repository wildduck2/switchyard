---
id: goto-for-cleanup
title: goto for cleanup
summary: C has no destructors, no finally, no defer. The idiom that replaces them is a forward goto to a chain of cleanup labels, which releases what was acquired in reverse order on every exit path, including the error paths.
minutes: 15
objectives:
  - Write a single-exit function whose error paths jump to a chain of cleanup labels
  - Release resources in the reverse of the order they were acquired, on every path
  - Use goto to break out of nested loops, and avoid jumping over an initialization
sources:
  - title: "Effective C, 2nd edition: Program structure and goto chains"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "goto statement"
    url: https://en.cppreference.com/w/c/language/goto
  - title: "Modern C, 3rd edition: Jumps"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "C statements"
    url: https://en.cppreference.com/w/c/language/statements
    kind: reference
    note: Labels, jumps and blocks, including the rules for what a goto may and may not jump over.
---

Other languages clean up for you. A destructor runs when an object leaves scope, a
`finally` block runs however the `try` exits, and a `defer` statement queues work for
the end of the function. C has none of these. When a function acquires something that
must be released, such as a file, a lock or memory, and then hits an error, it has to
release it by hand, on that path and on every other path too. The idiom that keeps this
manageable, and that you will see throughout real C, the Linux kernel included, is a
forward `goto` to a chain of cleanup labels. `goto` has a bad reputation from its use
as a general jump, and this disciplined use is the widely accepted exception.

## The problem goto solves

A function acquires A, then B, then C, and any acquisition can fail. If C fails, you
must release B and A. If B fails, you release A. If all succeed, you release C, B and
A. Writing that with nested `if`s repeats the release calls and nests the real work so
deep that it is hard to read. The `goto` chain writes each release once, in reverse
order, and every error path jumps into the chain at the right place.

To show the shape without a real resource, since files and memory come in later
modules, here is a pool of numbered slots. `acquire` hands out the next slot or
returns `-1`, and `release` gives one back. The structure is the same as with a real
resource.

```c
#include <stdio.h>

static int in_use = 0;
static int acquire(char name, int fail) {
    if (fail) { printf("acquire %c: FAILED\n", name); return -1; }
    int slot = ++in_use;
    printf("acquire %c: slot %d\n", name, slot);
    return slot;
}
static void release(char name, int slot) {
    printf("release %c: slot %d\n", name, slot);
    in_use--;
}

static int run(int fail_b, int fail_c) {
    int rc = -1;                       // assume failure until the work finishes
    int a = acquire('A', 0);
    if (a < 0) goto done;
    int b = acquire('B', fail_b);
    if (b < 0) goto release_a;
    int c = acquire('C', fail_c);
    if (c < 0) goto release_b;

    printf("work with A, B, C\n");
    rc = 0;                            // success

    release('C', c);
release_b:
    release('B', b);
release_a:
    release('A', a);
done:
    return rc;
}

int main(void) {
    printf("== all succeed ==\n");  run(0, 0);
    printf("== C fails ==\n");      run(0, 1);
    printf("== B fails ==\n");      run(1, 0);
    printf("in_use left: %d\n", in_use);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra goto.c -o goto && ./goto
== all succeed ==
acquire A: slot 1
acquire B: slot 2
acquire C: slot 3
work with A, B, C
release C: slot 3
release B: slot 2
release A: slot 1
== C fails ==
acquire A: slot 1
acquire B: slot 2
acquire C: FAILED
release B: slot 2
release A: slot 1
== B fails ==
acquire A: slot 1
acquire B: FAILED
release A: slot 1
in_use left: 0
```

Read the three cases. When all succeed, the work runs and the releases happen in the
order C, B, A, the reverse of acquisition. When C fails, `goto release_b` skips the C
release, since C was never acquired, and runs B then A. When B fails, `goto release_a`
runs only A. The last line, `in_use left: 0`, is the invariant that matters. Every slot
acquired on every path was handed back, which is what the chain is for.

Three habits make the pattern reliable:

- One return. The function returns in one place, `done:`, and every path reaches it.
- Reverse order. The labels appear in reverse order of acquisition, so falling through
  them releases the newest first, the order most resources expect.
- Jump past what you did not acquire. A failed acquisition jumps to the label below its
  own release, because it has nothing of its own to release.

```tip Set the result pessimistically
Start `rc` at the failure value and set it to success only after the work is done.
Then every error path, which jumps straight to the releases, carries the failure value
out without a line of its own to set it.
```

## goto also breaks nested loops

`break` leaves only the innermost loop. To leave two loops at once, the clean tool is
a forward `goto` to a label just past the outer loop, instead of a flag you test at
every level. Here is a search for the first pair of factors of a number:

```c
#include <stdio.h>
int main(void) {
    int target = 12;
    int fi = -1, fj = -1;
    for (int i = 2; i <= 9; i++) {
        for (int j = 2; j <= 9; j++) {
            if (i * j == target) {
                fi = i; fj = j;
                goto found;          // leave both loops at once
            }
        }
    }
found:
    printf("%d = %d x %d\n", target, fi, fj);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra grid.c -o grid && ./grid
12 = 2 x 6
```

A `break` in the inner loop would leave only the inner loop, and the outer loop would
keep going. The `goto found` leaves both. That is the other use of `goto` that stays
readable, a single forward jump out of a structure, never a jump backward or into
one.

```quiz
id: cleanup-order
question: "In the slot example, `run(0, 1)` makes acquiring C fail. Which releases run, and in what order?"
options:
  - text: "B then A"
    correct: true
    why: "`goto release_b` skips the C release, since C was never acquired, and falls through B then A."
  - text: "C then B then A"
    why: C was never acquired, so its release is skipped by jumping to `release_b`.
  - text: "A then B"
    why: "The labels fall through newest-first, so `release_b` runs B, then `release_a` runs A."
  - text: "None, because the function failed"
    why: The chain exists so that failure paths still release what was acquired, and A and B were.
explain: "The jump lands at `release_b`, releasing B, then falls through to `release_a`, releasing A. C is skipped because it was never acquired. The order is B, A, the reverse of acquisition."
```

```quiz
id: why-single-exit
question: "Why set `rc = -1` at the top and `rc = 0` only after the work succeeds?"
options:
  - text: "So every error path, which jumps straight to the cleanup labels, carries the failure value out without its own assignment"
    correct: true
    why: The failure value is already in place, so a jump to cleanup returns it unchanged.
  - text: "Because goto cannot be used in a function that returns a value"
    why: "`goto` has nothing to do with the return type, and the function returns an `int` without trouble."
  - text: "Because C initializes all locals to -1 anyway"
    why: C does not initialize locals, and an uninitialized local holds an indeterminate value.
  - text: "To make the compiler skip the cleanup on success"
    why: The cleanup runs on success too, and the chain releases C, B, A after the work.
explain: "Starting at the failure value means each error path can jump to cleanup and return without setting `rc`. Only the success path overwrites it with 0."
```

## Keep a function's cleanup balanced

A cleanup chain is correct when it releases everything it acquired, on every path, and
nothing it did not. The check for that is simple, because the slot count must return
to zero.

```task
id: balanced-cleanup
title: Release on every path
goal: |
  In `~/lab/expressions-control-and-functions/clean`, `run(fail_b, fail_c)` in
  `clean.c` acquires three slots and must release every one it got, in reverse order,
  whether it succeeds or fails partway. The starter leaks on one failure path. Fix
  the goto chain so `slots_in_use()` is 0 after every call, and `run` returns 0 on
  success and -1 on any failure.
hints:
  - "A failed acquisition should jump to the label just below its own release, not to `done`."
  - "Releasing C's slot only makes sense when C was acquired, so a C failure jumps past it."
  - "The labels must fall through newest first, `release_b` and then `release_a`."
folder: /home/learner/lab/expressions-control-and-functions/clean
setup: |
  mkdir -p /home/learner/lab/expressions-control-and-functions/clean
  cd /home/learner/lab/expressions-control-and-functions/clean
  [ -f clean.h ] || cat > clean.h <<'H'
  int run(int fail_b, int fail_c);
  int slots_in_use(void);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "clean.h"
  int main(void) { run(0, 1); printf("%d\n", slots_in_use()); return 0; }
  M
  [ -f clean.c ] || cat > clean.c <<'C'
  #include "clean.h"
  static int in_use = 0;
  static int acquire(int fail) { if (fail) return -1; return ++in_use; }
  static void release(void) { in_use--; }
  int slots_in_use(void) { return in_use; }
  int run(int fail_b, int fail_c) {
      int rc = -1;
      int a = acquire(0);
      if (a < 0) goto done;
      int b = acquire(fail_b);
      if (b < 0) goto release_a;
      int c = acquire(fail_c);
      if (c < 0) goto done;        /* BUG: leaks b and a */
      rc = 0;
      release();          /* c */
  release_b:
      release();          /* b */
  release_a:
      release();          /* a */
  done:
      return rc;
  }
  C
checks:
  - name: every path releases what it acquired
    run: |
      cy-test /home/learner/lab/expressions-control-and-functions/clean <<'T'
      #include <cy/assert.h>
      #include "clean.h"
      CY_TEST(balanced) {
          CY_ASSERT_EQ(run(0, 0), 0);
          CY_ASSERT_EQ(slots_in_use(), 0);
          CY_ASSERT_EQ(run(0, 1), -1);
          CY_ASSERT_EQ(slots_in_use(), 0);
          CY_ASSERT_EQ(run(1, 0), -1);
          CY_ASSERT_EQ(slots_in_use(), 0);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/expressions-control-and-functions/clean
  cat > clean.c <<'C'
  #include "clean.h"
  static int in_use = 0;
  static int acquire(int fail) { if (fail) return -1; return ++in_use; }
  static void release(void) { in_use--; }
  int slots_in_use(void) { return in_use; }
  int run(int fail_b, int fail_c) {
      int rc = -1;
      int a = acquire(0);
      if (a < 0) goto done;
      int b = acquire(fail_b);
      if (b < 0) goto release_a;
      int c = acquire(fail_c);
      if (c < 0) goto release_b;
      rc = 0;
      release();          /* c */
  release_b:
      release();          /* b */
  release_a:
      release();          /* a */
  done:
      return rc;
  }
  C
  cy-build .
```

````mistakes
A forward `goto` may jump over a declaration, but if it skips that variable's
initializer and then uses the variable, the variable is read uninitialized. GCC
compiles this without a word, and Clang catches the dangerous path:

```console
$ clang -std=c23 -Wall -Wextra gskip.c -o gskip
gskip.c:4:9: warning: variable 'limit' is used uninitialized whenever 'if' condition is true [-Wsometimes-uninitialized]
    4 |     if (ok) goto use;
      |         ^~
gskip.c:7:20: note: uninitialized use occurs here
    7 |     printf("%d\n", limit);
      |                    ^~~~~
gskip.c:4:5: note: remove the 'if' if its condition is always false
    4 |     if (ok) goto use;
      |     ^~~~~~~~~~~~~~~~
gskip.c:5:5: note: variable 'limit' is declared here
    5 |     int limit = 100;      // goto jumps over this initialization
      |     ^
1 warning generated.
```

The `goto use` can jump past `int limit = 100;`, so on that path `limit` is read
before it has a value. GCC says nothing, and what the program prints on that path can
change with the optimization level, because reading an uninitialized variable has no
defined result. Clang names the path with `-Wsometimes-uninitialized`. Declare and initialize the variables
a cleanup chain needs before the first `goto` that could skip them, so that no jump can
leave one unset.
````
