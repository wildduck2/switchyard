---
id: the-vm
title: "The stack VM"
summary: "Execute the compiler's bytecode on a stack machine with a dispatch loop, local variables in stack slots, and jumps for if, while, and and or."
minutes: 28
objectives:
  - "Run bytecode with an instruction pointer, a value stack and a dispatch loop"
  - "Keep local variables in stack slots and explain how a block creates and drops them"
  - "Execute forward and backward jumps, and short-circuit and/or with a conditional jump"
sources:
  - title: "Crafting Interpreters: A Virtual Machine"
    url: https://craftinginterpreters.com/a-virtual-machine.html
  - title: "Crafting Interpreters: Jumping Back and Forth"
    url: https://craftinginterpreters.com/jumping-back-and-forth.html
  - title: "Crafting Interpreters: Local Variables"
    url: https://craftinginterpreters.com/local-variables.html
resources:
  - title: "Stack machines and register machines"
    url: https://www.usenix.org/legacy/events/vee05/full_papers/p153-yunhe.pdf
    kind: article
    note: "Why real VMs often pick registers over a stack, with measurements."
---

The compiler can now turn a program into a chunk. This lesson writes the other half: a
**virtual machine** that executes it. The machine is small. It has a **stack** of values, an
**instruction pointer** that says which byte to run next, and a loop that fetches, decodes and
performs one instruction at a time. That loop is called the **dispatch loop**, and the last
lesson of this module makes it fast. Today it is a `switch`.

## The machine's state

Everything the machine needs lives in one global struct, `vm`:

```c
typedef struct {
  Chunk *chunk;      /* the bytecode being run */
  uint8_t *ip;       /* the next byte to execute */
  Value stack[STACK_MAX];
  Value *stack_top;  /* one past the last value */
} VM;
```

`ip` is a plain pointer into the chunk's code array, not an index: reading the next byte is `*ip++`,
and a jump is pointer arithmetic. `stack` is a fixed array of 256 values, and `stack_top`
points at the first free slot, so an empty stack has `stack_top == stack`. `push` writes at
`stack_top` and moves it up; `pop` moves it down and reads. Both are already written. Keeping
the stack a fixed array rather than a growing one is a deliberate choice that costs a limit
now and gets lifted in the functions lesson.

```text
              stack (grows up)
   slot 0 | 10 |
   slot 1 |  3 |   <- stack_top points here, one past the last value
   slot 2 |    |
```

## The dispatch loop

`run` is one function with a loop around a `switch` on the opcode byte. Each case does its
work on the stack and goes round again. A handful of small macros keep the cases readable:

```c
#define READ_BYTE() (*vm.ip++)
#define READ_CONSTANT() (vm.chunk->constants.values[READ_BYTE()])

#define BINARY_OP(make, op) \
  do { \
    if (!IS_NUMBER(peek(0)) || !IS_NUMBER(peek(1))) { \
      runtime_error("Operands must be numbers."); \
      return INTERPRET_RUNTIME_ERROR; \
    } \
    double b = AS_NUMBER(pop()); \
    double a = AS_NUMBER(pop()); \
    push(make(a op b)); \
  } while (false)
```

`BINARY_OP` is written once for `+ - * / < >`. It checks that both operands are numbers
(`peek(0)` is the top, `peek(1)` the one below, neither is removed), pops the right operand
first because it was pushed last, and pushes the result. `make` is `NUMBER_VAL` for arithmetic
and `BOOL_VAL` for comparisons, so the same macro builds either kind of value. The
`do { } while (false)` wrapper makes the macro behave as one statement; the mistake at the end
of this lesson is about why.

```c
for (;;) {
  switch (READ_BYTE()) {
  case OP_CONSTANT: push(READ_CONSTANT()); break;
  case OP_ADD:      BINARY_OP(NUMBER_VAL, +); break;
  case OP_NEGATE:
    if (!IS_NUMBER(peek(0))) { runtime_error("Operand must be a number."); return INTERPRET_RUNTIME_ERROR; }
    push(NUMBER_VAL(-AS_NUMBER(pop())));
    break;
  case OP_PRINT:    value_print(pop()); printf("\n"); break;
  case OP_RETURN:   return INTERPRET_OK;
  }
}
```

`runtime_error` prints the message and then `[line N] in script`, where the line comes from the
chunk's parallel `lines` array indexed by how far `ip` has moved. That is why the compiler
stamped every byte. The error returns `INTERPRET_RUNTIME_ERROR`, and `main` turns that into
exit code 70.

## Locals live on the stack

A **local variable** needs no name at run time. When the compiler sees `var a = 1;` inside a
block, it compiles the initializer, and the value it leaves on the stack **is** the variable.
The compiler remembers that `a` is in slot 0, and every later use of `a` compiles to
`OP_GET_LOCAL 0`, which copies the value in slot 0 to the top. Assignment is `OP_SET_LOCAL`,
which writes the top into the slot but leaves it there, since an assignment is an expression
with a value. When the block ends, the compiler emits one `OP_POP` per local it declared, and
the slots vanish. The compiler tracks scopes, which the reference `compiler.c` now does:

```c
case OP_GET_LOCAL: push(vm.stack[READ_BYTE()]); break;
case OP_SET_LOCAL: vm.stack[READ_BYTE()] = peek(0); break;
```

Two lines. All the work happened at compile time: finding which slot a name is in is done once,
by the compiler, and at run time a variable is an array index. This is much of why bytecode
machines are fast. For now `var` is only allowed inside a block, because top-level variables
live somewhere else, which is the subject of the hash-table lesson.

```text
{ var a = 2; var b = 3; print a * b; }

after var a      after var b      after the two gets   after multiply
 [ 2 ]            [ 2, 3 ]         [ 2, 3, 2, 3 ]       [ 2, 3, 6 ]
slot 0            slots 0, 1                            print pops 6; the block's
                                                         end pops 3, then 2
```

## Jumps

`if`, `while`, `and` and `or` all compile to **jumps**: instructions whose operand is a distance
to move `ip`. A jump has a two-byte operand, high byte first, read by `READ_SHORT`:

```c
#define READ_SHORT() (IP += 2, (uint16_t)((IP[-2] << 8) | IP[-1]))

case OP_JUMP:          { uint16_t o = READ_SHORT(); vm.ip += o; break; }
case OP_JUMP_IF_FALSE: { uint16_t o = READ_SHORT(); if (is_falsey(peek(0))) vm.ip += o; break; }
case OP_LOOP:          { uint16_t o = READ_SHORT(); vm.ip -= o; break; }
```

The compiler does not know how far to jump when it emits the instruction, because the code
that will be jumped over has not been written yet. So it emits a **placeholder** distance
(`0xffff`), remembers where it is, compiles the body, and then goes back and **patches** the real
distance. That trick is called **backpatching**, and it is why a single pass is enough. A
`while` loop is the same idea in reverse: `OP_LOOP` jumps backward to the condition, and the
distance is known at once.

`OP_JUMP_IF_FALSE` does not pop the condition. Both paths do, explicitly, as the disassembler
shows for `if (1 > 2) print 1; else print 2;`:

```console
$ printf 'if (1 > 2) print 1; else print 2;\n' | ./prog --dis
== script ==
0000    1 OP_CONSTANT         0 '1'
0002    | OP_CONSTANT         1 '2'
0004    | OP_GREATER
0005    | OP_JUMP_IF_FALSE    5 -> 15
0008    | OP_POP
0009    | OP_CONSTANT         2 '1'
0011    | OP_PRINT
0012    | OP_JUMP            12 -> 19
0015    | OP_POP
0016    | OP_CONSTANT         3 '2'
0018    | OP_PRINT
0019    2 OP_RETURN
```

The condition is false, so the jump at offset 5 skips to offset 15, past the then-branch. Each
branch begins with `OP_POP` to drop the condition value. The `OP_JUMP` at 12 is what the
then-branch uses to hop over the else-branch. `and` and `or` use the same conditional jump:
`a and b` jumps over `b` when `a` is falsey, and the falsey `a` is the result, still on the
stack. That is **short-circuit** evaluation, with no special instruction.

```console
$ printf 'print nil or 7;\nprint 0 and 8;\n' | ./prog
7
8
$ printf 'print -true;\n' | ./prog
Operand must be a number.
[line 1] in script
$ echo $?
70
```

`0 and 8` prints `8` because only `false` and `nil` are falsey in Quill; `0` is a value like any
other, so `and` goes on to the right side.

```quiz
id: vm-stack-trace
question: "Inside a block, `{ var a = 2; var b = 3; print a * b; }` runs. How many values are on the stack the moment before `OP_PRINT` executes?"
options:
  - text: "3: the two locals, and the product 6 on top"
    correct: true
    why: "`a` and `b` occupy slots 0 and 1 for the whole block. The two gets push copies, MULTIPLY replaces them with 6, and PRINT is about to pop that 6."
  - text: "1: just the product"
    why: "The locals do not disappear until the block ends; they are the first two values on the stack."
  - text: "4: both locals and both copies"
    why: "That is the stack right before OP_MULTIPLY. MULTIPLY pops the two copies and pushes one result."
  - text: "0: print pops everything"
    why: "OP_PRINT pops exactly one value."
explain: "Slots 0 and 1 hold `a` and `b` until the block's closing brace pops them. The gets push copies, OP_MULTIPLY turns two copies into one product, so three values remain when OP_PRINT runs."
```

```quiz
id: vm-jump-pop
question: "`OP_JUMP_IF_FALSE` leaves the condition on the stack. What does the compiler do about that?"
options:
  - text: "It emits an explicit `OP_POP` at the start of both the then-branch and the else-branch"
    correct: true
    why: "Whichever way the jump goes, the condition is still there, so each destination discards it."
  - text: "It emits one `OP_POP` before the jump"
    why: "Popping before the jump would remove the value the jump needs to test."
  - text: "Nothing: the stack is cleaned up when the block ends"
    why: "Only locals are cleaned up at the end of a block, and the condition is not a local."
  - text: "`OP_JUMP_IF_FALSE` pops it only when the jump is taken"
    why: "It never pops, in either case. The compiler's explicit pops are what balance the stack."
explain: "A conditional jump that does not pop is more flexible: `and` and `or` need the tested value as their result. For if statements the compiler pops it by hand on both paths."
```

```task
id: write-the-vm
title: Write the dispatch loop
goal: |
  In `~/lab/project-vm/vm`, the compiler now handles blocks, `var` inside blocks, `if`, `while`,
  `and` and `or`, and `main.c` runs a program by default. `run.c` is a stub whose `run` returns at
  once. Write `run()`, the dispatch loop for:

  - `OP_CONSTANT`, `OP_NIL`, `OP_TRUE`, `OP_FALSE`, `OP_POP`;
  - `OP_GET_LOCAL` and `OP_SET_LOCAL` (a slot index relative to `vm.stack`);
  - `OP_EQUAL`, `OP_GREATER`, `OP_LESS`, `OP_ADD`, `OP_SUBTRACT`, `OP_MULTIPLY`, `OP_DIVIDE`, `OP_NOT`,
    `OP_NEGATE`, `OP_PRINT`;
  - `OP_JUMP`, `OP_JUMP_IF_FALSE`, `OP_LOOP`, and `OP_RETURN`.

  A non-number operand to arithmetic is a runtime error: call `runtime_error` and return
  `INTERPRET_RUNTIME_ERROR`.
hints:
  - "Define `READ_BYTE`, `READ_SHORT` and `READ_CONSTANT` as macros over `vm.ip`; write `BINARY_OP` once."
  - "Pop the right operand first: `double b = AS_NUMBER(pop()); double a = AS_NUMBER(pop());`."
  - "`OP_JUMP_IF_FALSE` only looks at the top with `peek(0)`; it never pops."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/the-vm.sh
  prepare_the_vm
checks:
  - name: Arithmetic, comparison and printing
    run: |
      printf 'print 1 + 2 * 3;\nprint (1 + 2) * 3;\nprint 10 / 4;\nprint 3 >= 3;\nprint !nil;\nprint 1 == 2;\nprint -4;\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      7
      9
      2.5
      true
      true
      false
      -4
  - name: Local variables live in stack slots and drop at the block end
    run: |
      printf '{ var a = 1; { var a = 2; print a; } print a; var b = a + 10; b = b * 2; print b; }\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      2
      1
      22
  - name: if, while, and and or
    run: |
      printf '{ var i = 0; while (i < 3) { print i; i = i + 1; } }\nif (1 > 2) print 1; else print 2;\nprint nil or 7;\nprint 0 and 8;\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      0
      1
      2
      2
      7
      8
  - name: A runtime error names its line and exits with 70
    run: |
      printf 'print 1;\nprint 1 + true;\n' | cy-run /home/learner/lab/project-vm/vm 2>&1 >/dev/null; echo "exit $?"
    expect: |
      Operands must be numbers.
      [line 2] in script
      exit 70
solution: |
  @include shared/the-vm-solve.sh
  solve_the_vm
  cd /home/learner/lab/project-vm/vm && printf '{ var i = 0; while (i < 3) { print i; i = i + 1; } }\n' | cy-run .
```

````mistakes
A macro that expands to several statements is a trap, because nothing marks where it ends. Here
`SWAP_IF_BIGGER` is meant to look like one statement, but it is a declaration followed by an
`if`. Used as the body of another `if`, only its first line is guarded, and the `else` has lost
its partner. GCC explains it, including the unguarded lines:

```console
$ gcc -std=c23 -Wall -Wextra bad.c -o bad
bad.c: In function 'main':
bad.c:4:3: error: expected expression before 'int'
    4 |   int t = a;                 \
      |   ^~~
bad.c:13:5: note: in expansion of macro 'SWAP_IF_BIGGER'
   13 |     SWAP_IF_BIGGER(x, y);
      |     ^~~~~~~~~~~~~~
bad.c:4:3: warning: macro expands to multiple statements [-Wmultistatement-macros]
bad.c:12:3: note: some parts of macro expansion are not guarded by this 'if' clause
   12 |   if (x != y)
      |   ^~
```

`BINARY_OP` is wrapped in `do { ... } while (false)` for exactly this reason: the whole body
becomes a single statement, so it can be an `if` body, and the semicolon you type after it
finishes the `while`. Every multi-line macro that behaves like a statement gets the same wrapper.
````
