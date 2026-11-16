---
id: setjmp
title: setjmp and longjmp
summary: "Jump straight out of deep calls back to a saved point with setjmp and longjmp, understand how setjmp returns twice, and learn which local variables are unsafe to trust after the jump."
minutes: 16
objectives:
  - Save a return point with setjmp and jump to it from any depth with longjmp
  - Explain how setjmp returns twice, with 0 the first time and the longjmp value after
  - Identify which locals are indeterminate after longjmp, and fix them with volatile
sources:
  - title: "cppreference: setjmp"
    url: https://en.cppreference.com/w/c/program/setjmp
  - title: "cppreference: longjmp"
    url: https://en.cppreference.com/w/c/program/longjmp
  - title: "N3220 (C23 working draft): 7.13 Nonlocal jumps <setjmp.h>"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "man7: setjmp(3)"
    url: https://man7.org/linux/man-pages/man3/setjmp.3.html
    kind: reference
    note: The glibc manual page, including which values survive a longjmp and the restrictions on where setjmp may appear.
  - title: "SEI CERT C: MSC22-C, use the setjmp and longjmp functions with care"
    url: https://wiki.sei.cmu.edu/confluence/display/c/MSC22-C.+Use+the+setjmp%28%29+and+longjmp%28%29+functions+with+care
    kind: article
    note: The rules on undefined uses, such as calling setjmp outside a simple controlling expression.
---

C has no exceptions. When a parser ten calls deep hits a malformed token, it cannot
`throw` and let the stack unwind; it must get an error back through every return in
between, or it must jump. The standard jump is **`setjmp`** and **`longjmp`** (from
`<setjmp.h>`): `setjmp` marks a spot, and `longjmp`, called from any depth below, returns
control straight to that spot, skipping every frame in between. It is C's one form of
non-local control flow, and it is powerful, sharp, and easy to misuse. This lesson shows
what it does and what it quietly breaks.

## setjmp returns twice

`setjmp(env)` saves the current execution context (the stack and registers it needs to
resume) into a **`jmp_buf`**, and returns 0. Later, `longjmp(env, value)` restores that
context, and execution continues as if `setjmp` had just returned, this time with
`value`. So the single line `setjmp(env)` appears to return twice: once with 0 when you
first reach it, and again with the longjmp value when a jump lands.

```c
#include <stdio.h>
#include <setjmp.h>

static jmp_buf env;

static void parse_field(int depth) {
    printf("parsing at depth %d\n", depth);
    if (depth == 3)
        longjmp(env, 42);           /* unwind straight back to setjmp */
    if (depth >= 5)
        return;                     /* ordinary base case */
    parse_field(depth + 1);
}

int main(void) {
    int rc = setjmp(env);           /* returns 0 the first time */
    if (rc == 0) {
        puts("setjmp returned 0, starting parse");
        parse_field(1);
        puts("this line is never reached");
    } else {
        printf("setjmp returned %d, jumped back\n", rc);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra jump.c -o jump
$ ./jump
setjmp returned 0, starting parse
parsing at depth 1
parsing at depth 2
parsing at depth 3
setjmp returned 42, jumped back
```

Follow the control flow. `setjmp` returns 0, so the `if (rc == 0)` branch runs and calls
`parse_field(1)`, which recurses to depth 3 and calls `longjmp(env, 42)`. That throws
away the three `parse_field` frames and the rest of the `if` branch, and lands back at
`setjmp`, which this time returns 42. Now `rc` is 42, so the `else` branch runs. The line
after `parse_field(1)` never executes. One detail of the contract: `longjmp` with a value
of 0 is turned into 1, so `setjmp` never sees 0 from a jump, only from the first call,
which keeps the "which return is this?" test reliable.

## What is unsafe after the jump

`longjmp` restores the registers `setjmp` saved. A local variable that lived in a register
and was changed after `setjmp` can be rolled back to its earlier value, because the
register was restored. The standard says it plainly: a non-`volatile` local that is
modified between `setjmp` and `longjmp` has an **indeterminate value** after the jump. The
fix is to mark such a variable `volatile`, which forces it to live in memory, where
`longjmp` does not touch it.

```c
#include <stdio.h>
#include <setjmp.h>

static jmp_buf env;

int main(void) {
    int plain = 1;              /* changed after setjmp, not volatile */
    volatile int safe = 1;      /* changed after setjmp, volatile */
    if (setjmp(env) == 0) {
        plain = 2;
        safe = 2;
        longjmp(env, 1);
    }
    printf("plain = %d, safe = %d\n", plain, safe);
    return 0;
}
```

At `-O0` the compiler keeps both variables in memory, so both survive:

```console
$ gcc -std=c23 -O0 -Wall -Wextra vol.c -o vol0
$ ./vol0
plain = 2, safe = 2
```

Turn the optimizer on, and the compiler keeps `plain` in a register across the call. The
`longjmp` restores that register, and `plain` reverts to 1; `safe`, pinned to memory by
`volatile`, keeps its new value:

```console
$ gcc -std=c23 -O2 -Wall -Wextra vol.c -o vol2
$ ./vol2
plain = 1, safe = 2
```

Look at that against the source: you assigned `plain = 2`, yet after the jump it reads 1.
The value you changed came back undone, and only on the optimized build, which is the kind
of bug that passes every debug test and fails in production. Any local you set between
`setjmp` and `longjmp` and still need after the jump must be `volatile`, or be a `static`
or global, which are never rolled back.

## Check yourself

```quiz
id: setjmp-returns
question: "`int rc = setjmp(env);` runs, then later `longjmp(env, 7)` is called from a deeper function. What values does the single `setjmp` call yield over the program's run?"
options:
  - text: "0 the first time it is reached, then 7 when the longjmp lands."
    correct: true
    why: setjmp returns 0 on the initial call and returns the longjmp value when a jump restores its context.
  - text: "7 both times."
    why: The first return is always 0; only the return caused by longjmp carries the value.
  - text: "0 both times."
    why: The jump makes setjmp return the longjmp value, 7, not 0, the second time.
  - text: "It returns once, with 7."
    why: "setjmp returns twice: once from the call itself and once from the longjmp back to it."
explain: "setjmp returns 0 when first called and the longjmp value afterward, so the if/else on its result picks the first run from the jumped-back run."
```

```quiz
id: trace-clobbered
question: "A non-volatile `int n` is set to 5 after `setjmp`, then a `longjmp` jumps back. At `-O2`, what is `n` after the jump?"
options:
  - text: Indeterminate; it may be the value it had before, because a register holding it was restored.
    correct: true
    why: A non-volatile local modified between setjmp and longjmp has an indeterminate value after the jump.
  - text: "Always 5, because the assignment ran."
    why: The assignment may have gone to a register that longjmp restored, undoing it; the value is not guaranteed.
  - text: "Always 0, because longjmp zeroes locals."
    why: longjmp does not zero anything; it restores saved registers, which can revert a non-volatile local.
  - text: It is a compile error to change a local after setjmp.
    why: It compiles; the problem is the indeterminate value at run time, not a diagnostic.
explain: "Mark such a local `volatile` so it lives in memory and survives the jump. Without it, the value after longjmp cannot be trusted."
```

## Build it yourself

```task
id: parser-recover
title: Recover from a deep error with longjmp
goal: |
  In `~/lab/the-standard-library/recover`, finish `run_parser()` in `parser.c`. It
  descends through nested fields and must abort to a single recovery point when it meets
  a bad field. Set up a `jmp_buf` with `setjmp`; if it returns 0, call `descend(1,
  fail_at)` and return 0 (no error). If `setjmp` returns non-zero, that is the depth the
  error happened at, so return it. `descend` is written for you and calls `longjmp(env,
  depth)` when `depth == fail_at`. The starter ignores the jump and always returns 0.
hints:
  - "`int rc = setjmp(env);` returns 0 the first time; `if (rc == 0) { descend(1, fail_at); return 0; }`."
  - "When `rc` is not 0 it is the longjmp value, the failure depth, so `return rc;`."
  - "`env` is the file-scope `jmp_buf` the starter already declares."
folder: /home/learner/lab/the-standard-library/recover
setup: |
  mkdir -p /home/learner/lab/the-standard-library/recover
  cd /home/learner/lab/the-standard-library/recover
  [ -f parser.h ] || cat > parser.h <<'H'
  int run_parser(int fail_at);
  H
  [ -f parser.c ] || cat > parser.c <<'C'
  #include <setjmp.h>
  #include "parser.h"

  static jmp_buf env;

  /* Written for you: longjmps back with the depth when it reaches fail_at. */
  static void descend(int depth, int fail_at) {
      if (fail_at > 0 && depth == fail_at) longjmp(env, depth);
      if (depth >= 5) return;
      descend(depth + 1, fail_at);
  }

  /* BUG: never arms setjmp, so a failure is not caught and it always says 0. */
  int run_parser(int fail_at) {
      (void)descend;
      (void)fail_at;
      return 0;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "parser.h"
  int main(void) {
      printf("%d %d\n", run_parser(0), run_parser(3));
      return 0;
  }
  M
checks:
  - name: a clean parse returns 0 and a failure returns its depth
    run: |
      cy-test /home/learner/lab/the-standard-library/recover <<'T'
      #include <cy/assert.h>
      #include "parser.h"
      CY_TEST(clean_parse) {
          CY_ASSERT_EQ(run_parser(0), 0);    /* no failure: reaches the base case */
      }
      CY_TEST(recovers_at_depth) {
          CY_ASSERT_EQ(run_parser(3), 3);
          CY_ASSERT_EQ(run_parser(1), 1);
          CY_ASSERT_EQ(run_parser(4), 4);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/the-standard-library/recover
  cat > parser.c <<'C'
  #include <setjmp.h>
  #include "parser.h"

  static jmp_buf env;

  static void descend(int depth, int fail_at) {
      if (fail_at > 0 && depth == fail_at) longjmp(env, depth);
      if (depth >= 5) return;
      descend(depth + 1, fail_at);
  }

  int run_parser(int fail_at) {
      int rc = setjmp(env);
      if (rc == 0) {
          descend(1, fail_at);
          return 0;
      }
      return rc;                 /* the failure depth longjmp sent back */
  }
  C
  cy-build .
```

````mistakes
A frequent misuse puts `setjmp` where its result cannot be tested, because the standard
only allows it as the whole controlling expression of an `if`, `while`, `switch` or a
comparison, or a bare statement. Assigning it into a struct field or using it inside a
larger expression is undefined:

```c
state->rc = setjmp(env);          /* undefined: not a permitted context */
if (a + setjmp(env) > 0) { ... }  /* undefined: part of a larger expression */
```

Keep it simple: `if (setjmp(env) == 0) { ... } else { ... }`, or `switch (setjmp(env))`.
And remember the other half of this module's warning: any local you still need after the
jump must be `volatile`, or the value you see may be the one from before you changed it.
````
