---
id: uninitialized
title: Uninitialized values
summary: "An uninitialized local holds an indeterminate value, and reading it is undefined. The symptom is a program that prints one thing under gcc, another under clang, and whose output you cannot rely on at all."
minutes: 15
objectives:
  - Explain why reading an uninitialized object is undefined, not merely unpredictable
  - See the same program print different values under different compilers and levels
  - Catch the read with valgrind and the compiler's warning, and fix it by initializing
sources:
  - title: "N3220: indeterminate values and initialization (6.7.10, 6.2.4)"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
  - title: "cppreference: initialization"
    url: https://en.cppreference.com/w/c/language/initialization
  - title: "Valgrind: Memcheck manual"
    url: https://valgrind.org/docs/manual/mc-manual.html
resources:
  - title: "GCC: warning options (-Wmaybe-uninitialized)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
    kind: reference
    note: The compile-time warning for a read the compiler can prove may be uninitialized.
---

A local variable with no initializer does not start at zero. It starts with whatever bits
were on the stack, and the standard calls that an **indeterminate value**. Reading one is
undefined behavior, not just "you get a random number". The difference matters: a random
number would at least be *some* number every time, but undefined means the compiler may
assume the read never happens and optimize on that basis, so two compilers, or two
optimization levels, can disagree about what your program even does. This lesson is the
smallest UB to write by accident and one of the easiest to catch once you know which tool
sees it.

## A case that falls through

Here is a function that maps a packet's kind to a priority, missing one case:

```c
#include <stdio.h>

int priority(int kind) {
    int p;                      // no initializer: indeterminate
    if (kind == 1) p = 10;
    else if (kind == 2) p = 20;
    // kind == 3 falls through: p was never assigned
    return p;
}

int main(void) {
    printf("%d\n", priority(3));
    return 0;
}
```

For `kind == 3` neither branch runs, so `return p` reads a value that was never written.
Build it both ways:

```console
$ gcc -std=c23 -O2 uninit.c -o uninit && ./uninit
0
$ clang -std=c23 -O2 uninit.c -o uninit && ./uninit
10
```

Same source, same input, two answers. GCC left whatever was in the slot (here `0`); Clang
reused a register that happened to hold `10` from computing the `kind == 1` path. Neither
is wrong, because the program has no defined behavior to be wrong about. You cannot predict
the value, and you must not: there is nothing there to predict.

## Who catches it

The compiler can sometimes see it at compile time. With `-Wall -Wextra`, GCC warns:

```console
$ gcc -std=c23 -O2 -Wall -Wextra uninit.c -o uninit
uninit.c: In function 'priority':
uninit.c:9:12: warning: 'p' may be used uninitialized [-Wmaybe-uninitialized]
    9 |     return p;
      |            ^
uninit.c:5:9: note: 'p' was declared here
    5 |     int p;                      // no initializer: indeterminate
      |         ^
```

The warning is `-Wmaybe-uninitialized`, with "maybe" because the compiler cannot always
prove a path is reachable. It depends on the optimizer's view, so it catches some cases and
misses others; never treat its silence as proof. The reliable tool at runtime is
**valgrind**, which tracks the definedness of every bit and reports the moment an
undefined value changes the program's behavior. This course's `cy-mem` grader runs it:

```console
$ cy-mem uninit
Conditional jump or move depends on uninitialised value
Use of uninitialised value
```

`cy-mem` condenses valgrind's output to the kinds of problem it found. "Use of
uninitialised value" is the indeterminate `p` reaching `printf`; "Conditional jump or move
depends on uninitialised value" is a branch taken on bits that were never set. valgrind
reports the undefined value where it is *used*, following it through the program, which is
why the report lands in `printf` rather than at the `return`.

Note which tool does *not* catch this. AddressSanitizer is quiet here, because the memory
is a validly allocated stack slot; ASan watches for out-of-bounds and use-after-free, not
for reading valid storage you never wrote. That split is why the graders run both ASan and
valgrind, as the memory module showed.

## The fix

Initialize. Either give `p` a default when you declare it, or make sure every path assigns
it. The honest default here is to handle the missing case:

```c
int priority(int kind) {
    int p = 0;                  // a defined starting value
    if (kind == 1) p = 10;
    else if (kind == 2) p = 20;
    return p;
}
```

With `p` initialized, the read is defined, both compilers agree, and `cy-mem` prints `ok`.
C23 gives you a second option when you want to be explicit that the compiler should zero
it: `int p = {};`, the empty-initializer syntax, zero-initializes any type. The rule to
carry out of here is blunt: a local has no value until you give it one, and reading it
before then is not a bad habit but undefined behavior.

```quiz
id: why-differ
question: "The `priority(3)` program prints `0` under gcc and `10` under clang at -O2. Why?"
options:
  - text: It reads an uninitialized variable, which is undefined, so each compiler may leave any value in the slot.
    correct: true
    why: With no defined value to preserve, the two compilers legitimately produce different results.
  - text: clang initializes locals to the last computed value and gcc initializes them to zero, by standard.
    why: The standard mandates neither; both leave an uninitialized local indeterminate, and the observed values are incidental.
  - text: The program has a syntax error that only clang tolerates.
    why: It compiles cleanly on both; the issue is the undefined read at runtime, not syntax.
  - text: "`kind == 3` is out of range for `int`."
    why: "3 is a perfectly ordinary int; the bug is that no branch assigns `p` for that case."
explain: Reading an uninitialized local is undefined. There is no value the program must produce, so gcc and clang may each leave whatever is convenient, and they differ.
```

```quiz
id: trace-which-tool
question: A function returns a local that one code path never assigns, and the value reaches printf. Which tool reliably reports it at runtime?
options:
  - text: valgrind, which tracks definedness and flags the use of the uninitialized value.
    correct: true
    why: valgrind follows which bits are defined and reports where an undefined value affects behavior.
  - text: AddressSanitizer, as a heap-buffer-overflow.
    why: The storage is a valid stack slot; ASan does not track reads of uninitialized valid memory.
  - text: The linker, which sees the uninitialized symbol.
    why: Definedness is a runtime property of a local; the linker has no view of it.
  - text: Nothing can catch it; uninitialized reads are invisible.
    why: valgrind catches them, and -Wmaybe-uninitialized catches some at compile time.
explain: valgrind tracks the definedness of every bit and reports the use of an uninitialized value. ASan does not, which is why the graders run both.
```

## Fix it yourself

```task
id: fix-uninitialized
title: Initialize until cy-mem is clean
goal: |
  In `~/lab/undefined-behavior-and-the-optimizer/prio`, `main.c` has a `priority`
  function whose local `p` is unassigned when `kind` is neither 1 nor 2, an
  uninitialized read that `cy-mem` reports. Fix it so every path produces a defined
  value, the program prints:

  ```
  0
  ```

  for `priority(3)`, and `cy-mem` reports `ok`.
hints:
  - "Give `p` a defined starting value at its declaration, so the fall-through case has one."
  - "`int p = 0;` (or handle the missing case explicitly) makes the read defined."
folder: /home/learner/lab/undefined-behavior-and-the-optimizer/prio
setup: |
  dir=/home/learner/lab/undefined-behavior-and-the-optimizer/prio
  mkdir -p "$dir"
  [ -f "$dir/main.c" ] && exit 0
  cat > "$dir/main.c" <<'C'
  #include <stdio.h>

  int priority(int kind) {
      int p;                      /* uninitialized */
      if (kind == 1) p = 10;
      else if (kind == 2) p = 20;
      return p;
  }

  int main(void) {
      printf("%d\n", priority(3));
      return 0;
  }
  C
checks:
  - name: the program prints a defined value
    run: cy-run /home/learner/lab/undefined-behavior-and-the-optimizer/prio
    expect: "0"
  - name: valgrind finds no uninitialized use
    run: cy-mem /home/learner/lab/undefined-behavior-and-the-optimizer/prio
    expect: ok
solution: |
  cd /home/learner/lab/undefined-behavior-and-the-optimizer/prio
  cat > main.c <<'C'
  #include <stdio.h>

  int priority(int kind) {
      int p = 0;                  /* defined starting value */
      if (kind == 1) p = 10;
      else if (kind == 2) p = 20;
      return p;
  }

  int main(void) {
      printf("%d\n", priority(3));
      return 0;
  }
  C
  cy-run .
```

````mistakes
A subtle version hides behind a branch the compiler cannot prove. If a value is set only
inside an `if` that "always runs in practice", `-Wmaybe-uninitialized` may stay silent and
the bug ships. valgrind still finds it, because it judges the actual run, not the proof:

```console
$ cy-mem prog
Use of uninitialised value
```

Do not read the absence of a compile-time warning as safety. The warning is a best effort
over paths the optimizer can see; valgrind's report is about the path your program actually
took. When a value's origin is a branch, initialize it at the declaration so there is no
path without a value, and let the later assignments overwrite the default.
````
