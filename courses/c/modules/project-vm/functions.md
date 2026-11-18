---
id: functions
title: "Functions and calls"
summary: "Compile functions into their own chunks, give every call a frame on a shared stack, and implement call, return, arity checks, stack overflow and a native function."
minutes: 30
objectives:
  - "Compile a function declaration into a function object with its own chunk"
  - "Explain a call frame: a return position and a window of the shared stack"
  - "Implement call and return, and report arity and recursion-depth errors"
sources:
  - title: "Crafting Interpreters: Calls and Functions"
    url: https://craftinginterpreters.com/calls-and-functions.html
  - title: "Crafting Interpreters: Native Functions"
    url: https://craftinginterpreters.com/calls-and-functions.html#native-functions
  - title: "cppreference: Function pointer"
    url: https://en.cppreference.com/w/c/language/pointer
resources:
  - title: "Anatomy of a stack frame"
    url: https://eli.thegreenplace.net/2011/09/06/stack-frame-layout-on-x86-64
    kind: article
    note: "The same idea one level down, in the real machine's calling convention."
---

So far the whole program is one chunk run from start to end. A function changes that: the
program now holds many pieces of code, and calling one means running its code and then coming
back to the instruction after the call. The machine needs to remember where it was, and each
call needs its own local variables. This lesson adds both, by turning the stack into the
standard **call stack** of **frames**.

## A function is a value with a chunk

When the compiler meets `fun add(a, b) { ... }` it starts a **new compiler** with its own chunk,
compiles the body into it, and wraps the result in an **`ObjFunction`**. That object is a heap
object like a string, with the same header, plus the things a call needs:

```c
typedef struct {
  Obj obj;
  int arity;          /* how many parameters */
  Chunk chunk;        /* its own bytecode, constants and lines */
  ObjString *name;
} ObjFunction;
```

The finished function object becomes a **constant** in the enclosing function's chunk, and the
declaration defines a variable holding it. The top-level program is compiled the same way, as a
function with no name that the VM calls to start. The disassembler prints each function's chunk
under its name:

```console
$ printf 'fun add(a, b) { return a + b; }\nprint add(1, 2);\n' | ./prog --dis
== <script> ==
0000    1 OP_CONSTANT         1 '<fn add>'
0002    | OP_DEFINE_GLOBAL    0 'add'
0004    2 OP_GET_GLOBAL       2 'add'
0006    | OP_CONSTANT         3 '1'
0008    | OP_CONSTANT         4 '2'
0010    | OP_CALL             2
0012    | OP_PRINT
0013    3 OP_NIL
0014    | OP_RETURN

== add ==
0000    1 OP_GET_LOCAL        1
0002    | OP_GET_LOCAL        2
0004    | OP_ADD
0005    | OP_RETURN
0006    | OP_NIL
0007    | OP_RETURN
```

Look at `add`'s body: its parameters `a` and `b` are `OP_GET_LOCAL 1` and `OP_GET_LOCAL 2`, not
0 and 1. **Slot 0 of every call belongs to the function being called**, the callee itself, which
sits on the stack just below its arguments. Parameters are ordinary locals starting at slot 1.
The last two instructions are the implicit `return nil` every function ends with.

In the caller, a call is: push the callee, push the arguments left to right, then `OP_CALL 2`,
where the operand is the argument count. The callee is found by looking *under* the arguments:
`peek(argc)`.

## The call frame

Two calls to the same function at the same time (recursion) need two sets of locals, and each
needs its own position in the code. A **call frame** records both:

```c
typedef struct {
  ObjFunction *function;
  uint8_t *ip;    /* where this call is up to */
  Value *slots;   /* the first stack slot this call owns */
} CallFrame;
```

The VM no longer has a single `ip` and `chunk`. It has an array of frames and a count, and `run`
works through the **top** frame. `slots` is a pointer *into the one shared value stack*: the
frame does not own memory, it names a window. Local `n` in a call is `slots[n]`, so the
two lines in the dispatch loop become `frame->slots[...]` instead of `vm.stack[...]`.

```text
   stack, growing up
   +---------+
   | <fn add>|  <- frame->slots  (slot 0: the callee)
   |    1    |     slot 1: a
   |    2    |     slot 2: b
   |   (tmp) |     temporaries of add's expressions
   +---------+  <- stack_top
   frames[0] = script        frames[1] = add   (frame_count = 2)
```

## Writing call and return

`call_value` is called by `OP_CALL`. It looks at what the callee is. A function gets a new
frame; anything else is an error:

```c
static bool call(ObjFunction *function, int argc) {
  if (argc != function->arity) {
    runtime_error("Expected %d arguments but got %d.", function->arity, argc);
    return false;
  }
  if (vm.frame_count == FRAMES_MAX) {
    runtime_error("Stack overflow.");
    return false;
  }
  CallFrame *frame = &vm.frames[vm.frame_count++];
  frame->function = function;
  frame->ip = function->chunk.code;
  frame->slots = vm.stack_top - argc - 1; /* the callee sits just below its arguments */
  return true;
}
```

The new frame's `slots` is computed from the stack, not allocated: the arguments are already
there, because the caller pushed them, so they become the callee's parameters without being
copied. `FRAMES_MAX` is 64 and the stack is `FRAMES_MAX * 256` values, so runaway recursion is
caught as `Stack overflow.` instead of writing past the array.

`OP_RETURN` pops the result, then calls `frame_return`, which pops the frame, throws away the
callee's whole window (`vm.stack_top = frame->slots`, which also removes the callee and its
arguments), and pushes the result for the caller. When the popped frame was the last one, the
program is over.

```c
bool frame_return(Value result) {
  CallFrame *frame = &vm.frames[--vm.frame_count];
  if (vm.frame_count == 0) { pop(); return false; }
  vm.stack_top = frame->slots;
  push(result);
  return true;
}
```

Errors now print a **stack trace**, one line per frame, innermost first:

```console
$ printf 'fun a() { b(); }\nfun b() { c(); }\nfun c() { c(1); }\na();\n' | ./prog
Expected 0 arguments but got 1.
[line 3] in c()
[line 2] in b()
[line 1] in a()
[line 4] in script
$ printf 'fun f() { f(); }\nf();\n' | ./prog 2>&1 | head -4
Stack overflow.
[line 1] in f()
[line 1] in f()
[line 1] in f()
```

## Native functions

Some functions cannot be written in the language: the clock, for one. A **native function** is a C
function the VM exposes as a value. Its type is a **function pointer**, and a native is a heap
object holding one, so it can sit in a global variable like any other value:

```c
typedef bool (*NativeFn)(int argc, Value *args, Value *result);
```

`call_value` runs a native immediately instead of pushing a frame: it calls the pointer with the
arguments (they are the top `argc` values on the stack), pops the arguments and the callee, and
pushes the result. A native returns `false` after calling `runtime_error` when it is misused.
`vm_init` defines `clock` this way.

```quiz
id: frame-slots
question: "`fun add(a, b)` is called as `add(10, 20)`. The call frame's `slots` points at stack slot S. Which expression is the value of `b`?"
options:
  - text: "`slots[2]`"
    correct: true
    why: "Slot 0 is the callee, slot 1 is `a`, slot 2 is `b`."
  - text: "`slots[1]`"
    why: "Slot 1 is `a`. Slot 0 is the function itself, which is why parameters start at 1."
  - text: "`slots[0]`"
    why: "Slot 0 holds the callee, not an argument."
  - text: "`slots[-1]`"
    why: "A frame's window starts at its callee; nothing below it belongs to this call."
explain: "The caller pushed the callee and then the arguments, so the window is `[callee, a, b]`. `b` is slot 2."
```

```quiz
id: frame-return
question: "A function with locals returns 7. What does `frame_return` do with the stack?"
options:
  - text: "Sets `stack_top` back to the frame's `slots`, discarding the callee, arguments and locals, then pushes 7"
    correct: true
    why: "Everything above `slots` belonged to the call, including the callee. The caller sees one new value: the result."
  - text: "Pops each local one at a time with `OP_POP`"
    why: "That is how a block ends. A return abandons the whole window in one move by resetting `stack_top`."
  - text: "Leaves the stack alone: the caller cleans it up"
    why: "Nothing else would clear the window, and the caller expects exactly the result to appear where the callee was."
  - text: "Copies 7 into slot 0 and leaves the rest"
    why: "Slot 0 becomes the result, but the stack above it is also cut back: the window is gone."
explain: "`frame_return` pops the frame and sets `vm.stack_top = frame->slots` before pushing the result. One assignment discards the whole window."
```

```task
id: write-the-frames
title: Write calls and returns
goal: |
  In `~/lab/project-vm/vm`, the compiler now compiles `fun` declarations, calls and `return`, the
  stack is `FRAMES_MAX * 256` values, and `run.c` has `OP_CALL` and `OP_RETURN` wired to two
  functions you write in `frame.c`. The object constructors are there already; `call_value` and
  `frame_return` are stubs. Write:

  - `call_value(callee, argc)`: a function value gets a new frame (checking that `argc` matches the
    arity with `Expected %d arguments but got %d.`, and that the frames are not full with
    `Stack overflow.`); a native runs at once and its result replaces the callee and arguments; any
    other value is the error `Can only call functions.`;
  - `frame_return(result)`: pop the frame, cut the stack back to its `slots`, push `result`, and
    return false when that was the last frame.
hints:
  - "The callee is `vm.stack_top - argc - 1`: that is the frame's `slots`. The arguments are already on the stack."
  - "For a native, call it with `args = vm.stack_top - argc`, then `vm.stack_top -= argc + 1;` and `push(result)`."
  - "On return, set `vm.stack_top = frame->slots` before pushing the result."
folder: /home/learner/lab/project-vm/vm
setup: |
  @include shared/functions.sh
  prepare_functions
checks:
  - name: Calls, recursion, function values and implicit nil
    run: |
      printf 'fun add(a, b) { return a + b; }\nprint add(1, 2);\nfun fib(n) { if (n < 2) return n; return fib(n - 1) + fib(n - 2); }\nprint fib(15);\nprint add;\nprint clock;\nfun noret() {}\nprint noret();\nprint clock() >= 0;\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      3
      610
      <fn add>
      <native fn>
      nil
      true
  - name: Locals inside a function, with nested blocks
    run: |
      printf 'fun f(a) { var b = a * 2; { var c = b + 1; return c; } }\nprint f(5);\nfun g(x) { return x + 1; }\nprint g(g(g(1)));\n' | cy-run /home/learner/lab/project-vm/vm
    expect: |
      11
      4
  - name: Wrong arity is a runtime error with a stack trace
    run: |
      printf 'fun a() { b(); }\nfun b() { c(); }\nfun c() { c(1); }\na();\n' | cy-run /home/learner/lab/project-vm/vm 2>&1 >/dev/null; echo "exit $?"
    expect: |
      Expected 0 arguments but got 1.
      [line 3] in c()
      [line 2] in b()
      [line 1] in a()
      [line 4] in script
      exit 70
  - name: Runaway recursion is a Stack overflow, not a crash; calling a non-function is an error
    run: |
      D=/home/learner/lab/project-vm/vm
      printf 'fun f() { f(); }\nf();\n' | cy-run "$D" 2>&1 | head -2
      printf 'var x = 1;\nx();\n' | "$D/prog" 2>&1
    expect: |
      Stack overflow.
      [line 1] in f()
      Can only call functions.
      [line 2] in script
solution: |
  @include shared/functions-solve.sh
  solve_functions
  cd /home/learner/lab/project-vm/vm && printf 'fun sq(n) { return n * n; }\nprint sq(7);\n' | cy-run .
```

````mistakes
The frame limit is what keeps a runaway recursion from writing past the end of `vm.frames`.
Delete the `FRAMES_MAX` check and `fun f() { f(); } f();` does exactly that. The 65th frame
lands on the field right after the array, `frame_count` itself, so the next indexing uses a
number that is a leftover pointer. UBSan sees it:

```console
$ gcc -std=c23 -g -fsanitize=address,undefined *.c -o bad
$ printf 'fun f() { f(); }\nf();\n' | ./bad 2>&1 | head -4
run.c:161:25: runtime error: index 989724927 out of bounds for type 'CallFrame [64]'
AddressSanitizer:DEADLYSIGNAL
=================================================================
==119215==ERROR: AddressSanitizer: SEGV on unknown address 0x560e32cfc6b0 (pc 0x5608aafc4d30 bp 0x7ffda61b29f0 sp 0x7ffda61b2840 T0)
```

Read the first line: the index is nonsense because the earlier overflow already corrupted the
counter, so the report names the *symptom*. When a sanitizer shows an impossible index like this,
look for a write that came before it. The fix is the check, and the lesson in it is the general
one: a fixed-size array needs a bound check at the place that grows it.
````
