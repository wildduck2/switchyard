---
id: test-suite
title: "Passing a test suite"
summary: "Turn a folder of C programs into a regression suite for the compiler, use its failures to find what is missing, and finish short-circuit && and ||."
minutes: 28
objectives:
  - Run a compiler against a suite of programs with known results and read its report
  - Use a failing suite as a to-do list, and a passing one as a safety net for later changes
  - Compile && and || so the right operand runs only when the left one does not decide the answer
sources:
  - title: "cppreference: logical operators"
    url: https://en.cppreference.com/w/c/language/operator_logical
  - title: "Nora Sandler: Writing a C Compiler, part 4 (logical operators)"
    url: https://norasandler.com/2017/12/15/Write-a-Compiler-4.html
  - title: "gcc: a Compiler testsuite"
    url: https://gcc.gnu.org/onlinedocs/gccint/Testsuites.html
  - title: "N3220: C2y working draft, 6.5.14 logical OR operator"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "c-testsuite"
    url: https://github.com/c-testsuite/c-testsuite
    kind: tool
    note: A public collection of small C programs with expected output, the kind of suite real small compilers are run against.
  - title: "Csmith: random C program generator"
    url: https://github.com/csmith-project/csmith
    kind: tool
    note: Generates valid programs to compare two compilers, the next step after a hand-written suite.
---

Eight lessons in, the compiler has grown a lot of behavior and has been checked one feature at a
time. A compiler is the kind of program where a fix in one place breaks something three files
away, and where a wrong answer looks like a right program. The only defence is a suite of programs
whose results are known, run after every change. This lesson builds the habit, and finishes the
last missing operators with it.

## A test is a program and an answer

Every file in `tests/` is a C program, and its first line says what running it must give:

```c
// exit: 20
int g;
int bump() { g = g + 1; return 1; }
int main() { g = 5; if (0 && bump()) return 99; return 20; }
```

The expectation is the *exit status*. It is crude, a byte, but it needs no output capture and
no files, and any behavior can be reduced to it by writing the program to return a number. The
runner is a short shell script. For each test it compiles with whatever compiler `CC` names,
assembles the x86-64 output and runs it under `cy-x86`, then compares:

```sh
#!/bin/sh
# run-tests.sh: compile every tests/*.c with $CC (default ./prog), run it, and compare its exit
# status with the "// exit: N" on the file's first line.
CC=${CC:-./prog}
# The self-hosted stages are x86-64 binaries; run such a compiler under cy-x86.
CCRUN=""; case "$(file -b "$CC" 2>/dev/null)" in *x86-64*) CCRUN=cy-x86;; esac
tmp=$(mktemp -d)
pass=0
fail=0
for t in tests/*.c; do
    want=$(sed -n '1s,^// exit: ,,p' "$t")
    if $CCRUN "$CC" "$t" > "$tmp/t.s" 2> /dev/null && x86_64-linux-gnu-gcc "$tmp/t.s" -o "$tmp/t" 2> /dev/null; then
        cy-x86 "$tmp/t" > /dev/null
        got=$?
    else
        got=compile-error
    fi
    if [ "$got" = "$want" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL $t: want $want, got $got"
    fi
done
rm -rf "$tmp"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
```

A test that does not compile counts as a failure with the word `compile-error`, so a crash in the
compiler and a wrong answer both show up in the same report. Because the compiler is a variable,
the same script can test the stage 2 compiler in the last lesson, which is itself an x86-64
binary, so the `CCRUN` line runs it under the emulator.

## A red suite is a to-do list

The compiler as you left it handles every feature in the course except two operators. Here is
the suite against it, with `&&` and `||` stubbed out:

```console
$ CC=bad/prog sh run-tests.sh
FAIL tests/s9-and.c: want 1, got compile-error
FAIL tests/s9-and0.c: want 0, got compile-error
FAIL tests/s9-eval.c: want 6, got compile-error
FAIL tests/s9-or.c: want 1, got compile-error
FAIL tests/s9-or0.c: want 0, got compile-error
FAIL tests/s9-prec.c: want 1, got compile-error
FAIL tests/s9-ptrguard.c: want 7, got compile-error
FAIL tests/s9-shortand.c: want 5, got compile-error
FAIL tests/s9-shortor.c: want 5, got compile-error
94 passed, 9 failed
```

Nine failures, all with the same word, and all named by the feature: the short-circuit tests, and
one that guards a pointer. Passing 94 of 103 is not "almost done"; it says exactly which behavior
is missing. The workflow is the one from your testing module: run the suite, take the first
failure, make it pass, run the suite again.

The same script is what keeps a change safe. Here is the suite after a small slip in the generator,
`setle` replaced by `setl`, an off-by-one in `<=`:

```console
$ CC=bad2/prog sh run-tests.sh
FAIL tests/s4-for.c: want 55, got 45
102 passed, 1 failed
```

Only one test notices, `s4-for`, whose loop uses `<=` and now stops one pass early. If the suite had
no loop with `<=`, the compiler would have gone on with a wrong operator and nobody would know
until a program did the wrong thing. A suite's value is the bugs it would catch, which is why every
bug you meet deserves a test of its own, and why the project's tests are programs that were written to
break the compiler one way each.

## Checking the tests themselves

An expected value in a test is a claim, and a claim can be wrong. The best oracle for a compiler's
tests is another compiler. If gcc compiles the same file and gets the same status, the
expectation is right:

```console
$ for t in tests/*.c; do gcc -w "$t" -o /tmp/g 2>/dev/null && /tmp/g >/dev/null; [ $? = $(sed -n "1s,^// exit: ,,p" "$t") ] || echo "gcc disagrees: $t"; done; echo checked $(ls tests/*.c | wc -l) programs
gcc disagrees: tests/s8-ifdef.c
checked 103 programs
```

gcc agrees with 102 of the 103 programs. The one it does not agree with is `s8-ifdef`, which asks
whether the macro `MYCC` is defined: your compiler's preprocessor step defines it, and gcc does
not. The disagreement is the point of that test. Checking a compiler against another one, a
*differential test*, is how real compilers find whole classes of bugs.

## Short-circuit evaluation

The two operators left are `&&` and `||`, and they are different from every operator so far: they do
not always evaluate both sides. C promises the evaluation order and the shortcut. For `a && b`, `a`
is evaluated first; if it is 0 the result is 0 and `b` is never evaluated; otherwise the result is 1
if `b` is non-zero and 0 if it is. For `a || b`, a non-zero `a` gives 1 and skips `b`. The value is
always 0 or 1, never `a` or `b` themselves.

That cannot be a stack-machine operator that evaluates both sides and pops them. It is a pair of
jumps, as the `if` was:

```text
  a && b

        evaluate a
        cmp $0, %rax
        je  .L.false.1        a is 0: the answer is 0 and b is skipped
        evaluate b
        cmp $0, %rax
        je  .L.false.1
        mov $1, %rax          both are non-zero: 1
        jmp .L.end.1
  .L.false.1:
        mov $0, %rax
  .L.end.1:
```

`a || b` is the mirror: `jne` to a `.L.true` label that sets 1. Here is the code for a program that calls
a function on the right of a false `&&`:

```console
$ cat tests/s9-shortand.c; sh cc-run.sh tests/s9-shortand.c; ./prog tests/s9-shortand.c | grep -E '^\.L|^  j|^  call|cmp'
// exit: 5
int g;
int bump() { g = g + 1; return 1; }
int main() { g = 5; 0 && bump(); return g; }
exit=5
  cmp $0, %rax
  je .L.false.1
  call bump
  cmp $0, %rax
  je .L.false.1
  jmp .L.end.1
.L.false.1:
.L.end.1:
  jmp .L.return.main
.L.return.main:
  jmp .L.return.bump
.L.return.bump:
```

The call to `bump` is between the first and the second `je`, and the first one jumps over it
when the left side is 0. The exit status is 5, since `g` was never incremented. The parser builds
`ND_LOGAND` and `ND_LOGOR` nodes with a lower precedence than `==`, and `!` is the unary `ND_NOT`
that compares with zero; what is missing is the code for the two binary operators, in `logic.c`:

```c
#include "cc.h"

void gen_logand(struct Node *n) {
    int c = new_label();
    gen_expr(n->lhs);
    printf("  cmp $0, %%rax\n");
    printf("  je .L.false.%d\n", c);
    gen_expr(n->rhs);
    printf("  cmp $0, %%rax\n");
    printf("  je .L.false.%d\n", c);
    printf("  mov $1, %%rax\n");
    printf("  jmp .L.end.%d\n", c);
    printf(".L.false.%d:\n", c);
    printf("  mov $0, %%rax\n");
    printf(".L.end.%d:\n", c);
}

void gen_logor(struct Node *n) {
    int c = new_label();
    gen_expr(n->lhs);
    printf("  cmp $0, %%rax\n");
    printf("  jne .L.true.%d\n", c);
    gen_expr(n->rhs);
    printf("  cmp $0, %%rax\n");
    printf("  jne .L.true.%d\n", c);
    printf("  mov $0, %%rax\n");
    printf("  jmp .L.end.%d\n", c);
    printf(".L.true.%d:\n", c);
    printf("  mov $1, %%rax\n");
    printf(".L.end.%d:\n", c);
}
```

```quiz
id: suite-and-value
question: "What does `return 5 && 7;` exit with?"
options:
  - "7, the last value evaluated"
  - "5, the first value"
  - text: "1, because the result of && is always 0 or 1"
    correct: true
    why: "In C a logical operator yields an int that is 1 for true and 0 for false, regardless of the operands' values."
  - "12"
explain: "`&&` and `||` yield 0 or 1. The code sets `%rax` to 1 or 0 at the end instead of leaving an operand's value there."
```

```quiz
id: suite-shortcircuit
question: "After `int g = 5; 1 || bump();` where `bump` increments `g`, what is `g`?"
options:
  - "6"
  - text: "5"
    correct: true
    why: "The left side is non-zero, so `||` is already true and its right side is never evaluated."
  - "0"
  - "Undefined, because the order of evaluation is unspecified"
explain: "`||` and `&&` are evaluated left to right and stop as soon as the result is known. That is also why `p && p->next` is safe."
```

```quiz
id: suite-red
question: "The suite reports `94 passed, 9 failed` after you stub out `&&` and `||`. What is the best next step?"
options:
  - "Rewrite the generator, because 9 failures means the design is wrong"
  - text: "Take the first failing test, make it pass, and run the suite again"
    correct: true
    why: "Each failure names a behavior. Fixing them one at a time, with the suite as the check, shows both progress and regressions."
  - "Delete the failing tests"
  - "Disable the suite until the compiler is finished"
explain: "A failing suite is a to-do list. The loop of fixing one thing and re-running is what keeps a large compiler from breaking itself."
```

## Make the suite pass

```task
id: short-circuit
title: Compile && and ||
goal: |
  In `~/lab/project-compiler/cc`, `tests/` holds 103 programs and `run-tests.sh` runs them all.
  The compiler passes 94. The nine that fail need `&&` and `||`, whose code is a stub in
  `logic.c` that stops with an error. Write `gen_logand(n)` and `gen_logor(n)`:

  - `&&`: one label number from `new_label()`; evaluate `n->lhs`; `cmp $0, %rax`; `je .L.false.N`;
    evaluate `n->rhs`; compare and `je .L.false.N` again; `mov $1, %rax`; `jmp .L.end.N`; the label
    `.L.false.N:` with `mov $0, %rax`; the label `.L.end.N:`;
  - `||`: the same shape with `jne .L.true.N` after each operand, `mov $0, %rax` and a jump to the
    end after both, then the label `.L.true.N:` with `mov $1, %rax`.

  Run `sh run-tests.sh` until the last line says `103 passed, 0 failed`.
hints:
  - "The two operators share everything but the jump condition and which constant comes first."
  - "The right operand sits between two jumps, so it only runs if the first jump was not taken."
  - "`sh run-tests.sh` prints each failing file with the status it wanted and the one it got."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/test-suite.sh
  prepare_test_suite
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: The whole suite passes
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh run-tests.sh | tail -n 1
    expect: 103 passed, 0 failed
  - name: The right side of && and || is skipped when the left decides
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s9-shortand.c && sh cc-run.sh tests/s9-shortor.c && sh cc-run.sh tests/s9-eval.c
    expect: "exit=5\nexit=5\nexit=6"
  - name: The result is 0 or 1, and && binds tighter than ||
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s9-and.c && sh cc-run.sh tests/s9-or.c && sh cc-run.sh tests/s9-prec.c && sh cc-run.sh tests/s9-ptrguard.c
    expect: "exit=1\nexit=1\nexit=1\nexit=7"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > logic.c <<'C'
  #include "cc.h"

  void gen_logand(struct Node *n) {
      int c = new_label();
      gen_expr(n->lhs);
      printf("  cmp $0, %%rax\n");
      printf("  je .L.false.%d\n", c);
      gen_expr(n->rhs);
      printf("  cmp $0, %%rax\n");
      printf("  je .L.false.%d\n", c);
      printf("  mov $1, %%rax\n");
      printf("  jmp .L.end.%d\n", c);
      printf(".L.false.%d:\n", c);
      printf("  mov $0, %%rax\n");
      printf(".L.end.%d:\n", c);
  }

  void gen_logor(struct Node *n) {
      int c = new_label();
      gen_expr(n->lhs);
      printf("  cmp $0, %%rax\n");
      printf("  jne .L.true.%d\n", c);
      gen_expr(n->rhs);
      printf("  cmp $0, %%rax\n");
      printf("  jne .L.true.%d\n", c);
      printf("  mov $0, %%rax\n");
      printf("  jmp .L.end.%d\n", c);
      printf(".L.true.%d:\n", c);
      printf("  mov $1, %%rax\n");
      printf(".L.end.%d:\n", c);
  }
  C
  cy-build .
  sh run-tests.sh
```

## When it goes wrong

````mistakes
A report that is all red. When every test fails with `compile-error`, the compiler itself
is broken, not the programs. Run it by hand on one file, which shows the compiler's own message
instead of the summary:

```console
$ ./prog tests/s9-and.c > /dev/null
cc: && is not implemented yet
```

That is the stub's message, and the summary line alone would not have told you.

Trusting a test that passes for the wrong reason. A test that returns the right number by
accident proves nothing: a loop sum that is right modulo 256, or an exit status that happens to
match garbage. When you add a test, make it fail on the compiler without the feature, and check the
expectation with gcc as above, before relying on it.
````
