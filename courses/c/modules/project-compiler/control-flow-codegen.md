---
id: control-flow-codegen
title: "Control flow"
summary: "Compile if, while and for into labels, compares and jumps, and give every construct labels of its own."
minutes: 25
objectives:
  - Lower an if/else and a loop to a compare, conditional jumps and labels
  - Compile while and for with the single loop node the parser builds for both
  - Generate label names that never collide, however many constructs a function has
sources:
  - title: "Nora Sandler: Writing a C Compiler, part 6 (conditionals)"
    url: https://norasandler.com/2018/06/27/Write-a-Compiler-6.html
  - title: "cppreference: if statement"
    url: https://en.cppreference.com/w/c/language/if
  - title: "cppreference: for loop"
    url: https://en.cppreference.com/w/c/language/for
resources:
  - title: "GNU as: symbols and local labels"
    url: https://sourceware.org/binutils/docs/as/Symbol-Names.html
    kind: reference
    note: Why a label starting with .L never reaches the object file's symbol table.
  - title: "Matt Godbolt: Compiler Explorer"
    url: https://godbolt.org/
    kind: tool
    note: Paste a loop and watch gcc turn it into the same labels and jumps, at any optimization level.
---

The processor has no `if` and no `while`. It has a comparison that sets flags, jumps that change
where the next instruction comes from, and **labels**, names for places in the code. Every
structured statement in C is built from those three. This lesson compiles them, and a program
can finally take a different path depending on its data.

## From a statement to a jump

Take `if (x < 5) x = 10; else x = 20;`. In assembly, there is no "then" and no "else", only a
straight line of instructions and two jumps that skip the part that should not run:

```text
        evaluate the condition into %rax
        cmp $0, %rax
        je  .L.else.1        if the condition was 0, jump over the "then" part
        ...then part...
        jmp .L.end.1         the "then" part ends by jumping over the "else" part
  .L.else.1:
        ...else part...
  .L.end.1:
```

`cmp $0, %rax` compares the value with zero and `je` ("jump if equal") takes the jump when it
was zero. In C, zero is false and anything else is true, which is why there is no separate
boolean type to check. The `1` in the label names is a number the generator picks for this one
`if`; a second `if` in the same file gets 2, and so on.

A loop is the same machinery with a jump that goes backwards:

```text
  .L.begin.1:
        evaluate the condition into %rax
        cmp $0, %rax
        je  .L.end.1         leave the loop when the condition is 0
        ...body...
        jmp .L.begin.1       and otherwise go round again
  .L.end.1:
```

## One node for both loops

A `while` is a `for` with nothing before the loop and nothing after the body. The parser takes
advantage of that: it builds the same `ND_FOR` node for both, with up to four children. A missing
part is a null pointer.

```c
    if (consume("while")) {
        struct Node *n = new_node(ND_FOR);
        skip("(");
        n->cond = expr();
        skip(")");
        n->then = stmt();
        return n;
    }
```

```text
  for (init; cond; inc) then

  ND_FOR
    init   a statement that runs once, before the loop (may be empty)
    cond   an expression tested before every pass (empty means forever)
    then   the body
    inc    an expression run after every pass (may be empty)
```

`ND_IF` has `cond`, `then` and `els`, where `els` is null when there is no `else`. The parser
also gives a `for` a scope of its own, so that `for (int i = 0; ...)` declares an `i` that is gone
after the loop, as in C.

## The generator

Both constructs need unique labels, and the generator keeps a counter for them. Every `if` and
every loop asks for a fresh number once and uses it in all of its labels:

```c
int new_label(void) {
    label_count = label_count + 1;
    return label_count;
}
```

The code for the two constructs is yours to write, in `flow.c`:

```c
#include "cc.h"

void gen_if(struct Node *n) {
    int c = new_label();
    gen_expr(n->cond);
    printf("  cmp $0, %%rax\n");
    printf("  je .L.else.%d\n", c);
    gen_stmt(n->then);
    printf("  jmp .L.end.%d\n", c);
    printf(".L.else.%d:\n", c);
    if (n->els)
        gen_stmt(n->els);
    printf(".L.end.%d:\n", c);
}

void gen_for(struct Node *n) {
    int c = new_label();
    if (n->init)
        gen_stmt(n->init);
    printf(".L.begin.%d:\n", c);
    if (n->cond) {
        gen_expr(n->cond);
        printf("  cmp $0, %%rax\n");
        printf("  je .L.end.%d\n", c);
    }
    gen_stmt(n->then);
    if (n->inc)
        gen_expr(n->inc);
    printf("  jmp .L.begin.%d\n", c);
    printf(".L.end.%d:\n", c);
}
```

`gen_stmt` dispatches `ND_IF` and `ND_FOR` to them. Both call back into `gen_stmt` for their
children, because a body can itself be an `if`, a loop or a block, and the labels of the inner
construct use their own numbers.

Here is the skeleton the compiler emits for the `if` above, and for a loop that counts down.
Only the compare, the jumps and the labels are shown; the arithmetic between them is the code
from the last two lessons:

```console
$ cat tests/s4-else.c; ./prog tests/s4-else.c | grep -E '^\.L|^  j|cmp \$0'; echo ---; cat tests/s4-countdown.c; ./prog tests/s4-countdown.c | grep -E '^\.L|^  j|cmp \$0'
// exit: 20
int main() { int x = 7; if (x < 5) x = 10; else x = 20; return x; }
  cmp $0, %rax
  je .L.else.1
  jmp .L.end.1
.L.else.1:
.L.end.1:
  jmp .L.return.main
.L.return.main:
---
// exit: 0
int main() { int i = 3; while (i) i = i - 1; return i; }
.L.begin.1:
  cmp $0, %rax
  je .L.end.1
  jmp .L.begin.1
.L.end.1:
  jmp .L.return.main
.L.return.main:
```

The two programs run:

```console
$ sh cc-run.sh tests/s4-else.c; sh cc-run.sh tests/s4-countdown.c; sh cc-run.sh tests/s4-collatz.c
exit=20
exit=0
exit=111
```

The third one is the Collatz sequence from 27, which takes 111 steps and mixes a loop, an `if`
and integer division. It is the kind of program that was impossible to write three lessons ago.

## The label names

Why `.L.else.1` and not `else`? Two reasons. A label that begins with `.L` is a **local label**:
the assembler uses it to resolve jumps inside the file and leaves it out of the object file's
symbol table, so it cannot clash with a function of the same name in another file. And every label
must be unique in the file, which the counter guarantees, since `if` constructs nest and repeat:

```console
$ cd bad && gcc -std=c23 *.c -o prog && ./prog ../tests/s4-nested.c > ../dup.s && cd .. && gcc dup.s -o dup 2>&1 | head -8
dup.s: Assembler messages:
dup.s:33: Error: symbol `.L.begin.1' is already defined
dup.s:83: Error: symbol `.L.end.1' is already defined
```

That output came from a version of `gen_if` and `gen_for` that always used 1 instead of calling
`new_label()`. The compiler printed no error, and neither did gcc's driver until the assembler ran:
the mistake is in the compiler and is reported by a tool that has never heard of C.

```quiz
id: flow-je
question: "What does `cmp $0, %rax` followed by `je .L.else.1` do?"
options:
  - text: "Jumps to `.L.else.1` when %rax is zero"
    correct: true
    why: "cmp subtracts without storing and sets the zero flag when the values are equal; je jumps when that flag is set."
  - "Jumps to `.L.else.1` when %rax is not zero"
  - "Sets %rax to zero and then jumps"
  - "Compares %rax with the label's address"
explain: "`cmp $0, %rax` sets the flags from `%rax - 0`, and `je` jumps when they say the two were equal. A false condition is 0, so the else part runs on false."
```

```quiz
id: flow-trace-loop
question: "A loop `while (i) i = i - 1;` is compiled with `.L.begin.1:` at the top and a `jmp .L.begin.1` at the bottom. Where is the test that ends the loop?"
options:
  - "At the bottom, just before the `jmp`"
  - text: "At the top, right after `.L.begin.1:`, as a `cmp` and a `je` to `.L.end.1`"
    correct: true
    why: "The condition is evaluated every pass before the body, and jumps out to the end label when it is 0."
  - "In the `jmp` instruction itself"
  - "It has none: the loop ends when `%rsp` reaches zero"
explain: "The test is the first thing in every pass. The backwards jump at the bottom only goes round again; the forward `je` at the top is what leaves."
```

```quiz
id: flow-labels
question: "A function contains two `if` statements. What happens if both use the labels `.L.else` and `.L.end` without numbers?"
options:
  - "The second one silently reuses the first one's code"
  - "gcc renames them automatically"
  - text: "The assembler rejects the file, because a label can be defined only once"
    correct: true
    why: "Labels are names for addresses; two places cannot have the same name."
  - "Nothing, because local labels are scoped to a function"
explain: "The generator must give every construct a label of its own. That is what the counter in new_label() is for."
```

## Write if and loops

```task
id: branches-and-loops
title: Compile if, while and for
goal: |
  In `~/lab/project-compiler/cc`, the parser builds `ND_IF` and `ND_FOR` nodes and `gen_stmt`
  hands them to `gen_if` and `gen_for` in `flow.c`, which are stubs that print nothing. Write them:

  - `gen_if(n)`: take one number from `new_label()`; evaluate `n->cond`; `cmp $0, %rax`; `je` to
    `.L.else.N`; run `n->then`; `jmp .L.end.N`; the label `.L.else.N:`; run `n->els` if it is
    not null; the label `.L.end.N:`;
  - `gen_for(n)`: take one number; run `n->init` if present; the label `.L.begin.N:`; if
    `n->cond` is present, evaluate it, compare with 0 and `je .L.end.N`; run `n->then`; evaluate
    `n->inc` if present; `jmp .L.begin.N`; the label `.L.end.N:`.

  `init` is a statement, so run it with `gen_stmt`; `cond` and `inc` are expressions, so use
  `gen_expr`. Test with `sh cc-run.sh tests/s4-for.c`, which should print `exit=55`.
hints:
  - "Print a label with `printf(\".L.else.%d:\\n\", c);` and a jump with `printf(\"  je .L.else.%d\\n\", c);`."
  - "A missing `cond` in `for (;;)` means no test at all, so skip the compare and the `je`."
  - "Call `new_label()` once at the top and keep the number in a local variable for all the labels."
folder: /home/learner/lab/project-compiler/cc
setup: |
  @include shared/control-flow-codegen.sh
  prepare_control_flow_codegen
checks:
  - name: The compiler builds without a warning
    run: cy-build /home/learner/lab/project-compiler/cc
    expect: ok
  - name: if, else and else if choose the right branch
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s4-if.c && sh cc-run.sh tests/s4-else.c && sh cc-run.sh tests/s4-elseif.c
    expect: "exit=10\nexit=20\nexit=2"
  - name: while and for loops run the right number of times
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && sh cc-run.sh tests/s4-while.c && sh cc-run.sh tests/s4-for.c && sh cc-run.sh tests/s4-forempty.c && sh cc-run.sh tests/s4-earlyret.c
    expect: "exit=45\nexit=55\nexit=5\nexit=3"
  - name: Nested constructs get labels of their own
    run: cd /home/learner/lab/project-compiler/cc && cy-build . >/dev/null && ./prog tests/s4-nested.c | grep '^\.L' | sort | uniq -d | wc -l && sh cc-run.sh tests/s4-nested.c && sh cc-run.sh tests/s4-collatz.c
    expect: "0\nexit=36\nexit=111"
solution: |
  cd /home/learner/lab/project-compiler/cc
  cat > flow.c <<'C'
  #include "cc.h"

  void gen_if(struct Node *n) {
      int c = new_label();
      gen_expr(n->cond);
      printf("  cmp $0, %%rax\n");
      printf("  je .L.else.%d\n", c);
      gen_stmt(n->then);
      printf("  jmp .L.end.%d\n", c);
      printf(".L.else.%d:\n", c);
      if (n->els)
          gen_stmt(n->els);
      printf(".L.end.%d:\n", c);
  }

  void gen_for(struct Node *n) {
      int c = new_label();
      if (n->init)
          gen_stmt(n->init);
      printf(".L.begin.%d:\n", c);
      if (n->cond) {
          gen_expr(n->cond);
          printf("  cmp $0, %%rax\n");
          printf("  je .L.end.%d\n", c);
      }
      gen_stmt(n->then);
      if (n->inc)
          gen_expr(n->inc);
      printf("  jmp .L.begin.%d\n", c);
      printf(".L.end.%d:\n", c);
  }
  C
  cy-build .
  sh cc-run.sh tests/s4-for.c
```

## When it goes wrong

````mistakes
**Reusing a label.** The compiler prints one number per construct, so the easy mistake is to
forget to ask for a new one. The assembler is the first tool to notice:

```console
$ cd bad && gcc -std=c23 *.c -o prog && ./prog ../tests/s4-nested.c > ../dup.s && cd .. && gcc dup.s -o dup 2>&1 | head -8
dup.s: Assembler messages:
dup.s:33: Error: symbol `.L.begin.1' is already defined
dup.s:83: Error: symbol `.L.end.1' is already defined
```

`symbol `.L.begin.1' is already defined` names the label and the line of the generated file; look
at that line in the `.s` and you see which construct produced it.

**A test that is off by one.** A loop that runs `i <= 10` instead of `i < 10` is wrong in the
source, not in the compiler, and the generated code is perfectly valid. When a loop's result is
wrong, read the `cmp` and the jump after it before suspecting the labels: `setle` and `setl`
differ by one iteration, and the compiler prints exactly the one the program asked for.
````
