---
id: setjmp
title: setjmp and longjmp
summary: "Jump straight out of deep calls back to a saved point with setjmp and longjmp, understand how setjmp returns twice and where the standard lets you call it, and learn which local variables are unsafe to trust after the jump."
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

C has no exceptions. When a parser ten calls deep hits a malformed token, it cannot `throw`
and let the stack unwind. It must get an error back through every return in between, or it
must jump. The standard jump is `setjmp` and `longjmp` from `<setjmp.h>`. `setjmp` marks a
spot, and `longjmp`, called from any depth below, returns control straight to that spot,
skipping every frame in between. It is C's one form of non-local control flow, and it is
easy to misuse. This lesson shows what it does, where you may write it, and what it breaks.

## setjmp returns twice

`setjmp(env)` saves the current execution context, the stack pointer and registers it needs
to resume, into a `jmp_buf`, and returns 0. Later, `longjmp(env, value)` restores that
context, and execution continues as if `setjmp` had just returned, this time with `value`. So
the single call `setjmp(env)` appears to return twice, once with 0 when you first reach it,
and again with the longjmp value when a jump lands. `jump.c` switches on the result:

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
    switch (setjmp(env)) {          /* 0 the first time, 42 after the jump */
    case 0:
        puts("setjmp returned 0, starting parse");
        parse_field(1);
        puts("this line is never reached");
        break;
    case 42:
        puts("setjmp returned 42, jumped back");
        break;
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

Follow the control flow. `setjmp` returns 0, so `case 0` runs and calls `parse_field(1)`,
which recurses to depth 3 and calls `longjmp(env, 42)`. That throws away the three
`parse_field` frames and the rest of `case 0`, and lands back at `setjmp`, which this time
returns 42, so `case 42` runs. The line after `parse_field(1)` never executes. One detail of
the contract is that `longjmp` with a value of 0 is turned into 1, so `setjmp` never sees 0
from a jump, only from the first call, which keeps the "which return is this?" test reliable.

The `switch` is not decoration. The standard allows `setjmp` in only a few places, and
saving its result with `int rc = setjmp(env);` is not one of them, even though GCC and
Clang compile that line without a warning. The Mistakes box at the end lists the places that
are allowed. When the jumper needs to send back more than a few known values, the portable
habit is to store the detail in a `static` variable before the `longjmp`, which is what the
task below does.

## What is unsafe after the jump

`longjmp` restores the registers `setjmp` saved. A local variable that lived in a register
and was changed after `setjmp` can be rolled back to its earlier value, because the register
was restored. The standard says it plainly. A non-`volatile` local that is modified between
`setjmp` and `longjmp` has an *indeterminate value* after the jump. The fix is to mark such a
variable `volatile`, which makes the compiler store and load it in memory every time, where
`longjmp` does not touch it. `vol.c` changes two locals, one of each kind:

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

Turn the optimizer on, and `plain` reverts to 1, while `safe`, which is `volatile`, keeps its
new value:

```console
$ gcc -std=c23 -O2 -Wall -Wextra vol.c -o vol2
$ ./vol2
plain = 1, safe = 2
```

The assembly shows how. This is the Arm64 output, from the `setjmp` call to the `printf`:

```console
$ gcc -std=c23 -O2 -S -o - vol.c | sed -n '/bl\t_setjmp/,/__printf_chk/p'
	bl	_setjmp
	cbz	w0, .L6
	ldr	w3, [sp, 28]
	mov	w2, 1
	adrp	x1, .LC0
	mov	w0, 2
	add	x1, x1, :lo12:.LC0
	bl	__printf_chk
```

`cbz w0, .L6` takes the first-return path when `setjmp` gives 0. On the path after the jump,
the arguments for `printf` are set up in `w0` to `w3`. Ubuntu builds with `_FORTIFY_SOURCE`,
so `printf` became `__printf_chk`, whose first argument, `w0`, is a checking level. `x1` is
the format string. `w2` is `plain`, and it is the constant 1. The compiler saw that nothing
reads `plain` between `plain = 2` and the `longjmp`, so it dropped that store. `w3` is `safe`,
loaded from the stack at `[sp, 28]`, because `volatile` keeps its store and its load. This is
a different mechanism from a restored register, and both are allowed, because the value is
indeterminate. You assigned `plain = 2`, yet after the jump it reads 1, and only on the
optimized build, which is the kind of bug that passes every debug test and fails in
production. Any local you set between `setjmp` and `longjmp` and still need after the jump
must be `volatile`, or be a `static` or global, which are never rolled back.

## Check yourself

```quiz
id: setjmp-returns
question: "`switch (setjmp(env))` runs, then later `longjmp(env, 7)` is called from a deeper function. What values does that one `setjmp` call yield over the program's run?"
options:
  - text: "0 the first time it is reached, then 7 when the longjmp lands."
    correct: true
    why: setjmp returns 0 on the initial call and returns the longjmp value when a jump restores its context.
  - text: "7 both times."
    why: The first return is always 0. Only the return caused by longjmp carries the value.
  - text: "0 both times."
    why: The jump makes setjmp return the longjmp value, 7, not 0, the second time.
  - text: "It returns once, with 7."
    why: setjmp returns twice, once from the call itself and once from the longjmp back to it.
explain: "setjmp returns 0 when first called and the longjmp value afterward, so a switch on its result tells the first run from the jumped-back run."
```

```quiz
id: trace-clobbered
question: "A non-volatile `int n` is set to 5 after `setjmp`, then a `longjmp` jumps back. At `-O2`, what is `n` after the jump?"
options:
  - text: Indeterminate. It may be the value it had before, because a register was restored or the store was dropped.
    correct: true
    why: A non-volatile local modified between setjmp and longjmp has an indeterminate value after the jump.
  - text: "Always 5, because the assignment ran."
    why: The assignment may have gone to a register that longjmp restored, or the optimizer may have dropped it, so the value is not guaranteed.
  - text: "Always 0, because longjmp zeroes locals."
    why: longjmp does not zero anything. It restores saved registers, which can revert a non-volatile local.
  - text: It is a compile error to change a local after setjmp.
    why: It compiles. The problem is the indeterminate value at run time.
explain: "Mark such a local `volatile` so it lives in memory and survives the jump. Without it, the value after longjmp cannot be trusted."
```

## Build it yourself

```task
id: parser-recover
title: Recover from a deep error with longjmp
goal: |
  In `~/lab/the-standard-library/recover`, finish `run_parser()` in `parser.c`. It
  descends through nested fields and must abort to a single recovery point when it meets a
  bad field. `descend` is written for you. When it reaches `fail_at`, it records the depth
  in the file-scope `failed_at` and calls `longjmp(env, 1)`. Arm the jump with
  `if (setjmp(env) == 0)`, and in that branch call `descend(1, fail_at)` and return 0, for
  no error. When `setjmp` returns again after the jump, return `failed_at`. The starter
  ignores the jump and always returns 0.
hints:
  - "`if (setjmp(env) == 0) { descend(1, fail_at); return 0; }` arms the jump in one of the places the standard allows."
  - "After that `if`, the jump has landed, so `return failed_at;`."
  - "`env` and `failed_at` are the file-scope variables the starter already declares."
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
  static int failed_at;          /* descend records the failing depth here before it jumps */

  /* Written for you: records the depth and longjmps back when it reaches fail_at. */
  static void descend(int depth, int fail_at) {
      if (fail_at > 0 && depth == fail_at) {
          failed_at = depth;
          longjmp(env, 1);
      }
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
  static int failed_at;

  static void descend(int depth, int fail_at) {
      if (fail_at > 0 && depth == fail_at) {
          failed_at = depth;
          longjmp(env, 1);
      }
      if (depth >= 5) return;
      descend(depth + 1, fail_at);
  }

  int run_parser(int fail_at) {
      if (setjmp(env) == 0) {    /* setjmp as one side of a comparison, a permitted place */
          descend(1, fail_at);
          return 0;
      }
      return failed_at;          /* the jump landed, and descend recorded the depth */
  }
  C
  cy-build .
```

````mistakes
A frequent misuse puts `setjmp` somewhere the standard does not allow it. There are four
permitted places. It can be the entire controlling expression of an `if`, `switch`, `while`,
`do` or `for`. It can be one side of a comparison such as `==` or `<` against an integer
constant, where that comparison is the entire controlling expression. It can be the operand
of `!`, where that is the entire controlling expression. Or it can be a whole expression
statement on its own, `setjmp(env);`. Anything else is undefined, including the assignment
most code writes:

```c
int rc = setjmp(env);             /* undefined: an initializer is not a permitted place */
state->rc = setjmp(env);          /* undefined: neither is an assignment */
if (a + setjmp(env) > 0) { ... }  /* undefined: part of a larger expression */
```

Neither GCC nor Clang warns about any of these, so the rule is yours to keep. Keep it simple
with `if (setjmp(env) == 0) { ... } else { ... }` or `switch (setjmp(env))`. And remember the
other half of this lesson's warning. Any local you still need after the jump must be
`volatile`, or the value you see may be the one from before you changed it.
````
