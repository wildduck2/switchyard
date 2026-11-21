---
id: the-call-stack
title: "The call stack"
summary: "JavaScript runs your code on one thread, and that thread does one thing at a time, pushing and popping function calls on a single call stack. This lesson watches the stack grow and shrink as functions call each other in last-in, first-out order. It reads a real stack trace from the top frame down to see the chain of calls at the moment of an error. It then proves that the stack is finite by overflowing it, which ends in `RangeError: Maximum call stack size exceeded`, the error that every runaway recursion ends in."
minutes: 24
objectives:
  - "Describe the call stack as the one place where function calls run, one at a time"
  - "Trace the push and pop order through nested calls, last in, first out"
  - "Read a stack trace from the innermost frame outward"
  - "Explain why the stack is finite and what overflows it"
sources:
  - title: "MDN: JavaScript Execution Model (Stack and Execution Contexts)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#stack_and_execution_contexts
  - title: "MDN: Call Stack (Glossary)"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Call_stack
  - title: "MDN: RangeError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/RangeError
resources:
  - title: "V8: Stack Trace API"
    url: https://v8.dev/docs/stack-trace-api
    kind: reference
    note: "How V8 records a stack trace when an error is created, why it keeps the top 10 frames by default and how `Error.stackTraceLimit` changes that number."
  - title: "MDN: Functions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Functions
    kind: docs
    note: "The guide to calling functions and returning from them, the two operations that push and pop every frame in this lesson."
---

## One thread, one stack

In the browser and in Node, JavaScript runs your code on a single thread. That thread has one call stack, a pile of function calls in which each call waits for the one above it to finish. When you call a function, a *frame* for it is *pushed* onto the top of the stack. When that function returns, its frame is *popped* off. The thread always works on whatever is on top, and nothing else runs until the stack is empty again.

Running one thing at a time is the most important fact about this runtime. Everything else in this module, such as timers, promises and the event loop, exists to schedule work around this one synchronous stack. Start by watching the stack itself.

## Last in, first out

Two functions call each other, and the script calls the first one. Logging as each one starts and returns shows the order in which the stack pushes and pops:

```console runnable
$ mkdir -p ~/lab/the-event-loop/call-stack

$ cd ~/lab/the-event-loop/call-stack

$ cat > order.ts <<'EOF'
function inner() {
  console.log("inner starts")
  console.log("inner returns")
}
function outer() {
  console.log("outer starts")
  inner()
  console.log("outer returns")
}
console.log("script starts")
outer()
console.log("script ends")
EOF

$ node order.ts
script starts
outer starts
inner starts
inner returns
outer returns
script ends
```

Read the order against the stack. The script frame runs and logs `script starts`, and then calls `outer`, which is pushed. `outer` logs `outer starts` and calls `inner`, which is pushed on top. `inner` runs to completion and is popped, so control returns to `outer`, which logs `outer returns` and is popped. Only then does the script frame continue to `script ends`. The last call pushed, `inner`, is the first to finish, so the order is *last in, first out*. `outer returns` prints after everything that `inner` did, because a caller cannot continue until the function it called has popped.

```quiz
id: cs-lifo
question: "In the run above, why does `outer returns` print after `inner returns`?"
options:
  - text: "`outer` called `inner` and cannot continue until the frame of `inner` pops off the stack, because the stack is last in, first out"
    correct: true
  - "`console.log` buffers the lines and prints them out of order, because output is asynchronous"
  - "`inner` runs on a separate thread that finishes first, because each function gets its own thread"
  - "`inner` is declared before `outer`, because declaration order decides when a function finishes"
explain: "The call stack is last in, first out. `outer` pushed `inner` and waits until `inner` returns and is popped. Only then does `outer` run its remaining line and pop in turn."
```

## Reading a stack trace

When an error is thrown and nothing catches it, Node prints the call stack as it stood at that moment. This is the *stack trace*. Each `at` line is one frame, with the innermost frame, where the error happened, at the top and the outermost caller at the bottom:

```console
$ cat > boom.ts <<'EOF'
function third() {
  throw new Error("boom")
}
function second() {
  third()
}
function first() {
  second()
}
first()
EOF

$ node boom.ts
file:///home/learner/lab/the-event-loop/call-stack/boom.ts:2
  throw new Error("boom")
  ^

Error: boom
    at third (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:2:9)
    at second (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:5:3)
    at first (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:8:3)
    at Object.<anonymous> (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:10:1)
    at Module._compile (node:internal/modules/cjs/loader:1929:14)
    at Object..js (node:internal/modules/cjs/loader:2060:10)
    at Module.load (node:internal/modules/cjs/loader:1651:32)
    at Module._load (node:internal/modules/cjs/loader:1443:12)
    at wrapModuleLoad (node:internal/modules/cjs/loader:261:19)
    at Module.executeUserEntryPoint [as runMain] (node:internal/modules/run_main:154:5)

Node.js v24.22.2
```

The output has four parts. The first three lines show where the error was thrown: the file and line number, the source line and a caret under the `throw`. Next comes the error itself, `Error: boom`. Then each `at` line is one frame. Last, Node prints its own version.

Read the frames from the top down as "`third` threw, `third` was called by `second`, and `second` was called by `first`." Each frame ends with a file, a line and a column. `boom.ts:2:9` points at `new Error("boom")`, because the trace is recorded when the error is created. `5:3` and `8:3` point at the calls `third()` and `second()`. `Object.<anonymous>` at `10:1` is the top level of the file, where `first()` is called. Node runs a file with no `import` or `export` as CommonJS, which wraps the code of the file in an anonymous function, so the top level shows up as a frame with no name. The `node:internal` frames below it are the module loader of Node, which called your file.

The trace is the live stack frozen at the throw. `first` is still on the stack, because it has not returned, when `third` at the top throws. That is why a stack trace is the first thing to read when you debug, because it lists the exact chain of calls that led to the failure, in order. The trace stops at ten frames, because V8 records only the top 10 frames by default, and `Error.stackTraceLimit` sets that number.

## The stack is finite

The stack has a limit. Each pushed frame uses memory, and the engine limits how deep the pile can go. A function that calls itself with no base case never returns, so frames pile up without ever popping until the limit is reached and the engine throws:

```console
$ cat > overflow.ts <<'EOF'
function recurse(n: number): number {
  return recurse(n + 1)
}
recurse(1)
EOF

$ node overflow.ts
file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2
  return recurse(n + 1)
  ^

RangeError: Maximum call stack size exceeded
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:3)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)
    at recurse (file:///home/learner/lab/the-event-loop/call-stack/overflow.ts:2:10)

Node.js v24.22.2
```

Every frame is `recurse`, because the stack holds nothing else by now. The top frame points at line 2 inside the newest call, and the nine below it point at the recursive call `recurse(n + 1)` at column 10. The real stack holds thousands of `recurse` frames, and the trace shows only the top 10.

This error is the usual sign of runaway recursion, such as a missing or unreachable base case, two functions that call each other forever or a getter that reads its own property. It is purely a depth limit. The fix is not a bigger stack but a base case that lets frames pop, or a loop in place of the recursion. You can catch it like any other error, and the second practice task does.

```quiz
id: cs-overflow
question: "What does `RangeError: Maximum call stack size exceeded` tell you?"
options:
  - text: "Frames were pushed and never popped, usually because of runaway recursion, until the stack reached its depth limit"
    correct: true
  - "The program used too much heap memory for its data, because the stack holds every object"
  - "A number went past `Number.MAX_SAFE_INTEGER`, because `RangeError` reports numbers out of range"
  - "A timer was scheduled too many times, because each timer uses a stack frame"
explain: "The call stack has a maximum depth. Recursion with no reachable base case keeps pushing frames that never pop, and when the pile goes past the limit the engine throws this `RangeError`."
```

```mistakes
- **Confusing the call stack with the heap.** The stack holds function calls in progress, and the heap holds objects and closures. "Maximum call stack size exceeded" is about call depth, not data size.
- **Reading a stack trace from the bottom up.** The top frame is where the error happened, and each line below is the caller of the one above. Start at the top.
- **Trying to fix a stack overflow by catching it and retrying.** The cause is runaway recursion. Give it a base case or turn it into a loop, because catching the error only hides the bug.
- **Assuming two things run at once.** There is one thread and one stack, so a function runs fully and pops before its caller continues. Anything that happens later is scheduled, not parallel, and the rest of this module shows how.
```

## Practice

```task
id: cs-trace-order
title: Trace the push and pop order
goal: |
  Work in `~/lab/the-event-loop/call-stack`. Write `nested.ts` with four parts:

  - A function `c` that prints `c in` and then `c out`.
  - A function `b` that prints `b in`, calls `c()` and then prints `b out`.
  - A function `a` that prints `a in`, calls `b()` and then prints `a out`.
  - A call to `a()` at the top level.

  Because the stack is last in, first out, the output of `node nested.ts` must be exactly:

  ```
  a in
  b in
  c in
  c out
  b out
  a out
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/call-stack
hints:
  - 'Inside `a`, print `"a in"`, call `b()` and then print `"a out"`, in that order.'
  - '`c` calls nothing, so it prints `"c in"` and `"c out"` and returns.'
  - 'The innermost call `c` finishes first, so `c out` prints before `b out`.'
checks:
  - name: The nested calls push and pop last in, first out
    run: cd /home/learner/lab/the-event-loop/call-stack && node nested.ts
    expect: |
      a in
      b in
      c in
      c out
      b out
      a out
solution: |
  cd ~/lab/the-event-loop/call-stack
  cat > nested.ts <<'EOF'
  function c() {
    console.log("c in")
    console.log("c out")
  }
  function b() {
    console.log("b in")
    c()
    console.log("b out")
  }
  function a() {
    console.log("a in")
    b()
    console.log("a out")
  }
  a()
  EOF
  node nested.ts
```

```task
id: cs-catch-overflow
title: Catch a stack overflow
goal: |
  Work in `~/lab/the-event-loop/call-stack`. Write `deep.ts` with two parts:

  - A function `countUp(n: number): number` that returns `countUp(n + 1)` and never stops.
  - A first call `countUp(1)` inside a `try` block whose `catch` prints the `name` of the caught error, not its message.

  Runaway recursion overflows the stack, so the output of `node deep.ts` must be exactly:

  ```
  RangeError
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/call-stack
hints:
  - 'The body is `return countUp(n + 1)`, with no base case, so it recurses until the stack overflows.'
  - 'Catch with `catch (e) { ... }` and print `(e as Error).name`.'
  - 'The overflow throws a `RangeError`, so its `name` is `"RangeError"`.'
checks:
  - name: The overflow is caught and reports RangeError
    run: cd /home/learner/lab/the-event-loop/call-stack && node deep.ts
    expect: RangeError
solution: |
  cd ~/lab/the-event-loop/call-stack
  cat > deep.ts <<'EOF'
  function countUp(n: number): number {
    return countUp(n + 1)
  }
  try {
    countUp(1)
  } catch (e) {
    console.log((e as Error).name)
  }
  EOF
  node deep.ts
```
