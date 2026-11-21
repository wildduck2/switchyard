---
id: fast-dispatch
title: "Fast dispatch"
summary: "Replace the dispatch switch with computed goto, a table of label addresses and a jump at the end of every handler, and measure the gain in executed instructions."
minutes: 26
objectives:
  - "Explain what a switch costs per instruction and what threaded dispatch changes"
  - "Use labels as values and goto *expr behind four macros, with a portable fallback"
  - "Compare two builds by instruction count, as a ratio, instead of by wall time"
sources:
  - title: "Crafting Interpreters: Optimization (computed goto)"
    url: https://craftinginterpreters.com/optimization.html
  - title: "GCC manual: Labels as Values"
    url: https://gcc.gnu.org/onlinedocs/gcc/Labels-as-Values.html
  - title: "valgrind Cachegrind manual"
    url: https://valgrind.org/docs/manual/cg-manual.html
resources:
  - title: "Eli Bendersky: Computed goto for efficient dispatch tables"
    url: https://eli.thegreenplace.net/2012/07/12/computed-goto-for-efficient-dispatch-tables
    kind: article
    note: "The classic measurement of this technique on a real interpreter."
---

The machine works. It runs closures and collects its own garbage. The last lesson makes the
dispatch loop faster, with one of the few C tricks that is not standard C. Nothing about what the
VM computes changes: the same bytecode produces the same output, and the only question is how many
instructions the *host CPU* spends getting from one bytecode instruction to the next.

## What a switch costs

Look at the shape of the loop from lesson 4:

```c
for (;;) {
  switch (READ_BYTE()) {
  case OP_ADD:  ...; break;
  case OP_NIL:  ...; break;
  /* ... */
  }
}
```

Every handler ends in `break`, which jumps back to the *top*, where the same code runs for every
opcode: fetch the byte, check it is no larger than the biggest case (the `default`), and do one
*indirect jump* through a table to the handler. That is two problems. There is a range check the
VM does not need, because the compiler only emits valid opcodes. And there is *one* indirect jump
instruction that every bytecode instruction passes through. A CPU's *branch predictor* guesses
where an indirect jump will go from its history; one jump that goes everywhere is hard to predict,
while many jump sites, each with its own habits (after `OP_GET_LOCAL` usually comes `OP_CONSTANT`),
are easier.

## Threaded code

*Threaded dispatch* gives every handler its own copy of the jump. GCC and Clang provide it as an
extension called *labels as values*: `&&label` is the address of a label, of type `void *`, and
`goto *ptr` jumps to an address held in a pointer. Build a table with one label address per
opcode, in opcode order, and each handler finishes by fetching the next byte and jumping straight
through the table:

```c
static const void *const dispatch_table[] = {&&L_OP_CONSTANT, &&L_OP_NIL, /* ... */};
goto *dispatch_table[READ_BYTE()];      /* the first instruction */

L_OP_NIL:
  push(NIL_VAL);
  goto *dispatch_table[READ_BYTE()];    /* the end of the handler: no loop, no range check */
```

Writing that by hand for 30 opcodes would be a mess, and keeping a switch version for compilers
without the extension would double it. The loop in `run.c` was already written once, with four macros
that mean different things in the two versions, and `dispatch.h` decides which. That is the file
you write:

| macro | switch version | computed-goto version |
| --- | --- | --- |
| `VM_BEGIN` | `for (;;) { switch (READ_BYTE()) {` | declare the table, then jump to the first handler |
| `CASE(op)` | `case op:` | `L_op:` (a label) |
| `NEXT` | `break` | `goto *dispatch_table[READ_BYTE()]` |
| `VM_END` | `default: ...; } }` | nothing |

Every handler in `run.c` already ends with `NEXT;`, so the loop body does not change at all. The
table is generated from the same X-macro list that defines the opcodes in `chunk.h`, so it can never
be out of order with the enum:

```c
#define LABEL_ADDR(name, kind) &&L_##name,
#define VM_BEGIN \
  static const void *const dispatch_table[] = {OPCODE_LIST(LABEL_ADDR)}; \
  NEXT;
#define VM_END
#define CASE(op) L_##op:
#define NEXT goto *dispatch_table[READ_BYTE()]
```

`L_##name` is the preprocessor's *token pasting*: for `OP_NIL` it makes the label name `L_OP_NIL`.
`OPCODE_LIST(LABEL_ADDR)` calls `LABEL_ADDR` once per opcode, so the table has one entry per label,
and if a handler's `CASE` is missing, the compiler stops with "label used but not defined". The
table is `static const`, built once by the compiler, not at run time.

## Not standard C

Labels as values are a *GNU extension*, not part of C23. GCC and Clang both accept it in
`-std=c23` mode, and both say so if you ask for strict conformance:

```console
$ gcc -std=c23 -Wall -Wextra -pedantic -c run.c -o /dev/null 2>&1 | head -4
run.c: In function 'run':
run.c:38:3: warning: taking the address of a label is non-standard [-Wpedantic]
   38 |   VM_BEGIN
      |   ^~~~~~~~
$ gcc -std=c23 -pedantic-errors -c run.c -o /dev/null 2>&1 | head -3
run.c: In function 'run':
run.c:38:3: error: taking the address of a label is non-standard [-Wpedantic]
```

That is why the header wraps the fast version in `#if defined(__GNUC__) || defined(__clang__)` and
falls back to the switch elsewhere: the same program builds on any C compiler, and only fast on
the two that support it. Clang spells the warning `-Wgnu-label-as-value`.

## Measuring it honestly

Wall-clock time is a poor judge here: it depends on the CPU's predictor, the load on the machine,
and the frequency it happened to run at. What the change guarantees is *fewer instructions
executed*, and that can be counted exactly. `cy-count` builds at `-O2` and reports how many
instructions the program executed under valgrind's cachegrind, a number that is the same every
time. These captures come from the sandbox's own machine, with `t10s` the switch build and `t10`
the computed-goto build, the before and after of this lesson. Compare them on a dispatch-heavy
program, a hot loop of locals and arithmetic, and express the result as a *ratio*:

```console
$ cat bench2.ql
{
  var i = 0;
  var sum = 0;
  while (i < 60000) {
    sum = sum + i * 2;
    i = i + 1;
  }
  print sum;
}
$ a=$(cd ../t10s && cy-count . ../bench2.ql); b=$(cy-count . ../bench2.ql); echo switch=$a goto=$b
switch=33985140 goto=30205313
$ awk -v a=$a -v b=$b 'BEGIN{printf "ratio %.3f\n", b/a}'
ratio 0.889
```

About 11% fewer instructions for the identical output. The branch-prediction benefit, which this
count does not capture, is separate and depends on the processor. Counting indirect jumps in the
generated assembly shows the structure change. On this Arm host the indirect jump is `br`, and the
switch build (`t10s`) has one of them while the goto build (`t10`) has ten, one per handler the
compiler did not merge, each jumping straight to the next opcode:

```console
$ for d in t10s t10; do printf "%s: " $d; gcc -std=c23 -O2 -S $d/run.c -I$d -o - | grep -cE '^\s*br\s+x'; done
t10s: 1
t10: 10
```

An x86-64 build, with `x86_64-linux-gnu-gcc`, shows the same shape with its own `jmp *` indirect
jump, one in the switch build and seven in the goto build.

```quiz
id: dispatch-cost
question: "What does computed goto remove or change compared with `for (;;) { switch (op) {...} }`?"
options:
  - text: "The shared range check and loop-back, and it gives each handler its own indirect jump"
    correct: true
    why: "Each handler ends by jumping to the next opcode's handler directly, so there is no common dispatch point."
  - text: "It makes the handlers themselves run faster"
    why: "The handler bodies are identical. Only how control reaches the next one changes."
  - text: "It lets the compiler skip bytecode instructions"
    why: "Every instruction still runs. The VM's output and instruction stream are unchanged."
  - text: "It replaces the bytecode with machine code"
    why: "That would be a JIT. This is still an interpreter. Only its loop is restructured."
explain: "A switch funnels every instruction through one range check and one indirect jump. Threaded dispatch replicates the jump at the end of every handler, which is fewer instructions and a friendlier shape for the branch predictor."
```

```quiz
id: dispatch-count
question: "Why does the check compare instruction counts as a ratio instead of timing the program?"
options:
  - text: "Instruction counts are deterministic, while wall time varies with load, frequency and the CPU's predictor"
    correct: true
    why: "The same binary on the same input executes the same number of instructions every run, so the comparison cannot flake."
  - text: "Time cannot be measured on Linux"
    why: "It can, and it is simply too noisy to assert on."
  - text: "A ratio is faster to compute than a difference"
    why: "Both are one subtraction or division. The point is determinism."
  - text: "Cachegrind measures cache misses, not instructions"
    why: "It reports both. `cy-count` reads the instruction total, the `I refs` line."
explain: "A grader must give the same verdict every time. Instruction counts are exact and repeatable, so comparing a build against a baseline as a ratio is robust where wall-clock time is not."
```

```task
id: write-the-dispatch
title: Switch to computed goto
goal: |
  In `~/lab/project-vm/vm`, `run.c` is written with the four macros `VM_BEGIN`, `VM_END`, `CASE`
  and `NEXT`, and `dispatch.h` defines them as a plain `switch`. Rewrite `dispatch.h` so that, on
  GCC and Clang, the loop uses computed goto:

  - a `static const void *const` table of label addresses, generated from `OPCODE_LIST`, one per
    opcode in order, declared in `VM_BEGIN`, which also jumps to the first handler;
  - `CASE(op)` as the label `L_##op:`, and `NEXT` as `goto *` through the table with the next byte;
  - the original switch macros kept in the `#else` branch, for other compilers.

  The checks run programs for the same output, require the goto in `dispatch.h`, and compare the
  instruction count against the switch build on a hot loop: it must be at least 5% lower.
hints:
  - "`#define LABEL_ADDR(name, kind) &&L_##name,` then `OPCODE_LIST(LABEL_ADDR)` inside the braces of the table."
  - "`NEXT` can be `goto *dispatch_table[READ_BYTE()]`. `VM_BEGIN` ends with `NEXT;`."
  - "`VM_END` is empty in the goto version: there is no loop to close."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/fast-dispatch.sh
  prepare_fast_dispatch
checks:
  - name: dispatch.h uses computed goto and builds with no warnings on GCC and Clang
    run: |
      D=/home/learner/lab/project-vm/vm
      [ "$(grep -c 'goto \*' $D/dispatch.h)" -ge 1 ] && echo uses-goto
      cy-build "$D"
      CC=clang cy-build "$D"
    expect: |
      uses-goto
      ok
      ok
  - name: The VM still computes the same results, closures and collector included
    run: |
      D=/home/learner/lab/project-vm/vm
      grep -q 'goto \*' "$D/dispatch.h" || echo no-goto
      printf 'fun fib(n) { if (n < 2) return n; return fib(n - 1) + fib(n - 2); }\nprint fib(12);\nfun counter() { var n = 0; fun next() { n = n + 1; return n; } return next; }\nvar a = counter();\nprint a();\nprint a();\nprint "run" + "time";\n{ var i = 0; while (i < 3) { print i; i = i + 1; } }\nvar s = "";\nvar j = 0;\nwhile (j < 3000) { s = s + "ab"; j = j + 1; }\nprint collections() > 0;\n' | cy-run "$D"
    expect: |
      144
      1
      2
      runtime
      0
      1
      2
      true
  - name: It executes at least 5 percent fewer instructions than the switch build
    run: |
      D=/home/learner/lab/project-vm/vm
      B=$(mktemp -d)
      cp "$D"/*.c "$D"/*.h "$B"/
      cat > "$B/dispatch.h" <<'H'
      #ifndef QL_DISPATCH_H
      #define QL_DISPATCH_H
      #include "chunk.h"
      #define VM_BEGIN for (;;) { switch (READ_BYTE()) {
      #define VM_END default: return INTERPRET_RUNTIME_ERROR; } }
      #define CASE(op) case op:
      #define NEXT break
      #endif
      H
      printf '{\n  var i = 0;\n  var sum = 0;\n  while (i < 60000) {\n    sum = sum + i * 2;\n    i = i + 1;\n  }\n  print sum;\n}\n' > "$B/bench.ql"
      a=$(cy-count "$B" "$B/bench.ql")
      b=$(cy-count "$D" "$B/bench.ql")
      rm -rf "$B"
      awk -v a="$a" -v b="$b" 'BEGIN { if (b < a * 0.95) print "faster"; else print "not faster" }'
    expect: faster
solution: |
  @include shared/fast-dispatch-solve.sh
  solve_fast_dispatch
  cd /home/learner/lab/project-vm/vm && printf 'print 1 + 2;\n' | cy-run .
```

````mistakes
The table is built from `OPCODE_LIST`, so it always matches the enum. The usual mistake is the
other direction: using `&&label` on a compiler flag that forbids extensions, or writing the macros
so that a `CASE` is missing. A strict build reports the extension itself:

```console
$ clang -std=c23 -pedantic -c run.c -o /dev/null 2>&1 | head -3
run.c:38:3: warning: use of GNU address-of-label extension [-Wgnu-label-as-value]
   38 |   VM_BEGIN
      |   ^
```

That warning is the compiler telling you the code is no longer portable C. It is acceptable
here because the header falls back to the switch when `__GNUC__` and `__clang__` are not defined.
When you use an extension, put it behind a macro like this one, in one file, with a fallback, so the
rest of the project stays standard C and a reader can see exactly where it stops being so.
````
