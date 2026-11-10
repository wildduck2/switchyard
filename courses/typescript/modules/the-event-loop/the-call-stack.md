---
id: the-call-stack
title: "The call stack"
summary: "JavaScript runs on one thread, and that thread does exactly one thing at a time by pushing and popping function calls on a single call stack. This lesson watches the stack grow and shrink as functions call each other in last-in-first-out order, reads a real stack trace from top frame to bottom to see the chain of calls frozen at the moment of an error, and proves the stack is finite by overflowing it — the `RangeError: Maximum call stack size exceeded` that every deep-recursion bug ends in."
minutes: 24
objectives:
  - "Describe the call stack as the single, synchronous place function calls run"
  - "Trace push and pop order through nested calls (last-in, first-out)"
  - "Read a stack trace from the innermost frame outward"
  - "Explain why the stack is finite and what overflows it"
sources:
  - title: "MDN: JavaScript execution model"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model
  - title: "MDN: Call stack (glossary)"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Call_stack
  - title: "MDN: RangeError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/RangeError
resources:
  - title: "MDN: Stack (glossary)"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Stack
    kind: reference
    note: "The data-structure definition — last-in, first-out — that the call stack is one instance of. The push/pop order this lesson traces is exactly this structure applied to function calls."
  - title: "MDN: Functions guide"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Functions
    kind: docs
    note: "How calling and returning from functions works, the operation that drives every push and pop on the stack. Background for the execution order traced here."
---

## One thread, one stack

JavaScript — in the browser and in Node — runs your code on a **single thread**. That thread has exactly one call stack: a pile of function calls, each waiting for the one above it to finish. When you call a function, a frame for it is **pushed** onto the top of the stack. When that function returns, its frame is **popped** off. The thread is always working on whatever is on top, and nothing else runs until the stack is empty again.

"One thing at a time" is the single most important fact about this runtime, and everything else in this module — timers, promises, the event loop — exists to schedule work *around* this one synchronous stack. Start by watching the stack itself.

## Push and pop, last in first out

Three functions call each other. Logging as each one enters and leaves shows the order the stack pushes and pops:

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

Read the order against the stack. The script frame runs and logs `script starts`, then calls `outer` — pushed. `outer` logs `outer starts` and calls `inner` — pushed on top. `inner` runs to completion and is popped, so control returns to `outer`, which logs `outer returns` and is popped. Only then does the script frame continue to `script ends`. The last call pushed (`inner`) is the first to finish: **last in, first out.** Notice `outer returns` prints *after* everything `inner` did — a caller cannot continue until the callee it is waiting on has popped.

```quiz
id: cs-lifo
question: "In the run above, why does `outer returns` print after `inner returns`?"
options:
  - text: "`outer` called `inner` and cannot continue until `inner`'s frame pops off the stack; the stack is last-in, first-out"
    correct: true
  - "`console.log` buffers and flushes the lines out of order"
  - "`inner` runs on a separate thread that finishes first"
  - "Arrow functions print before regular functions"
explain: "The call stack is LIFO. `outer` pushed `inner` and is suspended until `inner` returns and is popped; only then does `outer` run its remaining line and pop in turn."
```

## Reading a stack trace

When an error is thrown and nobody catches it, the runtime prints the call stack as it stood at that instant — the **stack trace**. Each `at` line is one frame, innermost (where the throw happened) at the top, the outermost caller at the bottom:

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
Error: boom
    at third (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:2:9)
    at second (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:5:3)
    at first (file:///home/learner/lab/the-event-loop/call-stack/boom.ts:8:3)
    ... (node internal module frames)
```

Read it top-down as "`third` threw, and `third` was called by `second`, which was called by `first`." The trace is the live stack frozen at the throw: `first` is still on the stack (it has not returned) when `third` at the top blows up. This is why a stack trace is the first thing to read when you debug — it is the exact chain of calls that led to the failure, in order. (The `file://` path is your file; the trimmed internal frames below are Node's own module loader.)

## The stack is finite

The stack is not infinitely tall. Each pushed frame uses memory, and the engine caps how deep the pile can go. A function that calls itself with no base case never returns, so frames pile up without ever popping — until the cap is hit and the engine throws:

```console
$ cat > overflow.ts <<'EOF'
function recurse(n: number): number {
  return recurse(n + 1)
}
recurse(1)
EOF

$ node overflow.ts
RangeError: Maximum call stack size exceeded
```

`RangeError: Maximum call stack size exceeded` is the signature of unbounded recursion — a missing or unreachable base case, a function that indirectly calls itself, a getter that reads its own property. It is purely a depth limit: the fix is never "make the stack bigger," it is to give the recursion a base case that lets frames pop, or to rewrite it as a loop. You can catch it like any other error, which the practice task does.

```quiz
id: cs-overflow
question: "What does `RangeError: Maximum call stack size exceeded` tell you?"
options:
  - text: "Function frames were pushed faster than they popped — usually unbounded recursion — until the stack hit its depth limit"
    correct: true
  - "The program used too much heap memory for its data"
  - "A number went past `Number.MAX_SAFE_INTEGER`"
  - "A timer was scheduled too many times"
explain: "The call stack has a finite maximum depth. Recursion with no reachable base case keeps pushing frames that never pop, and when the pile exceeds the limit the engine throws this `RangeError`."
```

```mistakes
- **Confusing the call stack with the heap.** The stack holds in-progress function calls; the heap holds objects and closures. "Maximum call stack size exceeded" is about call depth, not data size.
- **Reading a stack trace bottom-up.** The top frame is where the error happened; each line below is the caller of the one above. Start at the top.
- **Trying to fix a stack overflow by catching it and retrying.** The cause is unbounded recursion. Give it a base case or make it a loop; catching only hides the bug.
- **Assuming two things run at once.** One thread, one stack: a function fully runs and pops before its caller resumes. Anything "later" is scheduled, not parallel — the rest of this module.
```

## Practice

```task
id: cs-trace-order
title: Trace the push and pop order
goal: |
  Work in `~/lab/the-event-loop/call-stack`. Write `nested.ts` with three functions — `a`, `b`, and `c` — where `a` calls `b` and `b` calls `c`. Each function should log `"<name> in"` when it starts and `"<name> out"` just before it returns. Call `a()` at the top level.

  The last-in-first-out order means the output must be exactly:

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
  - 'Log `"a in"`, then call `b()`, then log `"a out"` — in that order inside `a`.'
  - '`c` has no inner call: it logs `"c in"` then `"c out"` and returns.'
  - 'The innermost call `c` finishes first, so `c out` prints before `b out`.'
checks:
  - name: The nested calls push and pop in LIFO order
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
  Still in `~/lab/the-event-loop/call-stack`, write `deep.ts` with a function `countUp(n: number): number` that calls itself with `n + 1` and never stops. Wrap the first call in a `try`/`catch`, and in the `catch` print the caught error's `name` (not its message).

  Because unbounded recursion overflows the stack, the caught error's name is:

  ```
  RangeError
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/call-stack
hints:
  - 'The body is just `return countUp(n + 1)` — no base case, so it recurses forever.'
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
