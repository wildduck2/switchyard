---
id: the-loop-variable-trap
title: "The loop-variable trap"
summary: "This is the best-known closure bug in JavaScript. A loop that builds closures with `var` ends up with every closure sharing one variable, so they all see the loop's final value instead of the value from their own iteration. This lesson reproduces the trap with three closures that all print `3`, and explains why one function-scoped `var` causes it. Then it fixes the bug with `let`, which gives each iteration its own binding, so the closures print `0`, `1` and `2` as intended. It ends with the workaround from before `let`, so that you can read old code that uses it."
minutes: 24
objectives:
  - "Reproduce the closure bug caused by `var` in a loop"
  - "Explain why one function-scoped `var` is shared by every closure"
  - "Fix the bug with `let` and its per-iteration binding"
  - "Recognize the old IIFE workaround in pre-ES6 code"
sources:
  - title: "MDN: Closures (Creating Closures in Loops: A Common Mistake)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures#creating_closures_in_loops_a_common_mistake
  - title: "MDN: for"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for
  - title: "TypeScript Handbook: Variable Declarations"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html
resources:
  - title: "MDN: let (Scoping Rules)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let#scoping_rules
    kind: reference
    note: "The section shows that a `let` belongs to the block that declares it, while a `var` belongs to the whole function. That difference is why the `var` loop in this lesson has only one variable for all its closures."
  - title: "MDN: for (Lexical Declarations in the Initialization Block)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for#lexical_declarations_in_the_initialization_block
    kind: reference
    note: "The section shows this bug with `setTimeout`, which logs `3` three times for a `var` and `0`, `1` and `2` for a `let`. It explains that with a `let` in the header, each iteration gets a new scope with new variables, set from the values of the previous iteration."
---

## The bug: three closures, one value

This is the trap in its simplest form. A loop builds three functions, each meant to return its own iteration number. They do not:

```console runnable
$ mkdir -p ~/lab/closures-and-scope/loop-trap

$ cd ~/lab/closures-and-scope/loop-trap

$ cat > trap-var.ts <<'EOF'
const fns: Array<() => number> = []
for (var i = 0; i < 3; i++) {
  fns.push(() => i)
}
console.log(fns[0]())
console.log(fns[1]())
console.log(fns[2]())
EOF

$ node trap-var.ts
3
3
3
```

Every function returns `3`, not `0`, `1` and `2`. The closures were meant to capture the `i` of their own iteration, but all three print the same final number.

## Why one `var` is shared

A `var` is function-scoped, not block-scoped. The `var i` in the `for` header is one binding for the whole loop, and the braces do not give each iteration its own `i`. All three arrow functions closed over that same variable. As the closures lesson showed, a closure holds a live reference, not a snapshot, so each one reads whatever `i` holds when it is called, not when it was created.

By the time the loop ends, `i` has been incremented to `3`, the value that failed the `i < 3` test and stopped the loop. So every closure, reading the one shared `i` after the loop, sees `3`. There is only ever one `i`, and it ends at `3`.

```quiz
id: lt-why-three
question: "Why do all three closures built with `var i` print `3`?"
options:
  - text: "Every closure reads the same variable, because `var i` is one function-scoped binding that holds `3` after the loop"
    correct: true
  - "Each closure captured its own copy of `i`, because the last iteration set every copy to `3`"
  - "`push` stored the same function three times, because the arrow functions have the same body"
  - "The arrow functions return the loop's length, because they cannot capture a loop variable"
explain: "A `var` in a `for` header is a single binding for the whole loop, not one per iteration. All the closures reference that one `i`, which ends at `3`. Closures read the live value when they are called, so all three print `3`."
```

## Fixing it with `let`

The fix changes one word. A `let` in a `for` header gets a new binding on each iteration. The language copies the value into a new binding on every pass, so each closure captures a different `i`:

```console runnable
$ cat > trap-let.ts <<'EOF'
const fns: Array<() => number> = []
for (let i = 0; i < 3; i++) {
  fns.push(() => i)
}
console.log(fns[0]())
console.log(fns[1]())
console.log(fns[2]())
EOF

$ node trap-let.ts
0
1
2
```

Now there are three separate `i` bindings, one for each iteration, and each closure closed over its own. `fns[0]` captured the binding from the iteration where `i` was `0`, `fns[1]` the one where it was `1`, and `fns[2]` the one where it was `2`. This binding per iteration is a deliberate feature of `let` in a `for` loop, and it is why the bug disappears. It backs up the rule from the lexical-scope lesson. If you prefer `let` and `const`, the most common closure bug never happens to you.

```quiz
id: lt-let-fix
question: "How does changing `var i` to `let i` fix the loop-closure bug?"
options:
  - text: "Each closure captures its own `i`, because a `let` in a `for` header gets a new binding on each iteration"
    correct: true
  - "The closures capture a snapshot, because `let` copies values where `var` shares references"
  - "The loop body runs in a separate thread, because `let` isolates each iteration"
  - "The closures stop capturing, because `let` turns off closures inside the loop"
explain: "A `let` in a `for` header creates a new binding on every iteration. Each closure closes over the binding from its own pass, so they hold `0`, `1` and `2` in three separate variables, not in one shared `var`."
```

## The IIFE workaround in old code

Before `let` existed, the fix was to create a new scope by hand on each iteration with an immediately invoked function. The loop passes `i` in as an argument, so the inner arrow function closes over the parameter, which is a new variable on each call:

```ts
const fns: Array<() => number> = []
for (var i = 0; i < 3; i++) {
  (function (captured) {
    fns.push(() => captured)
  })(i)
}
```

Each pass of the loop calls the function with the current `i`. Its parameter `captured` is a new binding, so each arrow function closes over a different value. You will see this pattern in code written before 2015 and should recognize it, but you should not write it, because `let` does the same thing in one word. The iife-and-module-scope lesson, next in this module, covers the immediately invoked function itself.

```mistakes
- **Using `var` in a loop that builds closures.** The one shared binding is the bug. Use `let`, which is bound per iteration.
- **Thinking `push` stored the same function by mistake.** The three functions are distinct, but they all close over the same `var i`. Switching to `let` fixes it without touching `push`.
- **Expecting the closure to remember the value at creation time.** It reads the live variable when called. With `var`, that value is the loop's final `3`.
- **Writing the IIFE workaround in new code.** It works, but `let` is the modern one-word fix. Keep the IIFE only for understanding old code.
```

## Practice

```task
id: lt-reproduce
title: Reproduce the trap
goal: |
  Work in `~/lab/closures-and-scope/loop-trap`. Write `broken.ts` with an array of three functions built in a `for` loop that uses `var` for the loop variable. Each function returns the loop variable. Print the results of calling the first, second and third function. Because the three functions share one `var`, they all print the final value.

  The output of `node broken.ts` must be exactly:

  ```
  3
  3
  3
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/loop-trap
hints:
  - 'Use `for (var i = 0; i < 3; i++)`.'
  - 'Push `() => i` into an array each iteration.'
  - 'All three closures share the one `var i`, which ends at `3`.'
checks:
  - name: The var loop prints the final value three times
    run: cd /home/learner/lab/closures-and-scope/loop-trap && node broken.ts
    expect: |
      3
      3
      3
solution: |
  cd ~/lab/closures-and-scope/loop-trap
  cat > broken.ts <<'EOF'
  const fns: Array<() => number> = []
  for (var i = 0; i < 3; i++) {
    fns.push(() => i)
  }
  console.log(fns[0]())
  console.log(fns[1]())
  console.log(fns[2]())
  EOF
  node broken.ts
```

```task
id: lt-fix
title: Fix it with let
goal: |
  Work in `~/lab/closures-and-scope/loop-trap`. Write `fixed.ts`, the same program as `broken.ts` but with `let` for the loop variable. Print the results of calling the first, second and third function. Each iteration now has its own binding.

  The output of `node fixed.ts` must be exactly:

  ```
  0
  1
  2
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/loop-trap
hints:
  - 'Change only `var i` to `let i`.'
  - 'A `let` in the `for` header is bound per iteration.'
  - 'Each closure now captures its own `i`.'
checks:
  - name: The let loop prints each iteration value
    run: cd /home/learner/lab/closures-and-scope/loop-trap && node fixed.ts
    expect: |
      0
      1
      2
solution: |
  cd ~/lab/closures-and-scope/loop-trap
  cat > fixed.ts <<'EOF'
  const fns: Array<() => number> = []
  for (let i = 0; i < 3; i++) {
    fns.push(() => i)
  }
  console.log(fns[0]())
  console.log(fns[1]())
  console.log(fns[2]())
  EOF
  node fixed.ts
```
