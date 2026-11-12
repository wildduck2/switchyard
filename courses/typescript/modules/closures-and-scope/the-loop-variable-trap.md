---
id: the-loop-variable-trap
title: "The loop-variable trap"
summary: "The most famous closure bug in JavaScript: a loop that builds closures with `var` ends up with every closure sharing one variable, so they all see the loop's final value instead of the value at their own iteration. This lesson reproduces the trap — three closures that all print `3` — explains why one function-scoped `var` is the culprit, and fixes it the modern way with `let`, which gives each iteration its own binding and makes the closures print `0`, `1`, `2` as you meant. It closes with the pre-`let` workaround so you can read old code that uses it."
minutes: 24
objectives:
  - "Reproduce the classic `var`-in-a-loop closure bug"
  - "Explain why one function-scoped `var` is shared by every closure"
  - "Fix the bug with `let` and its per-iteration binding"
  - "Recognize the old IIFE workaround in pre-ES6 code"
sources:
  - title: "MDN: Closures — creating closures in loops"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures#creating_closures_in_loops_a_common_mistake
  - title: "MDN: for statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for
  - title: "TypeScript Handbook: Variable Declarations"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html
resources:
  - title: "MDN: let — scoping rules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let#scoping_rules
    kind: reference
    note: "The per-iteration binding behavior that makes `let` fix this bug. The reference states that a `let` in a `for` header is bound fresh each iteration — the exact property this lesson leans on."
  - title: "V8 blog: the cost of let in loops (historical)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for#lexical_declarations_in_the_initialization_block
    kind: docs
    note: "How a `for` header's lexical declaration is scoped to the loop body and re-bound each pass — the mechanism behind the fix, in reference form."
---

## The bug: three closures, one value

Here is the trap in its simplest form. A loop builds three functions, each meant to return its own iteration number. They do not:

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

Every function returns `3`, not `0`, `1`, `2`. The closures were supposed to capture the `i` of their own iteration; instead all three print the same final number.

## Why one var is shared

A `var` is function-scoped, not block-scoped. The `var i` in the `for` header is **one single binding** for the whole loop — the braces do not give each iteration its own `i`. All three arrow functions closed over that *same* variable. Closures hold a live reference, not a snapshot (the point from the closures lesson), so each one reads whatever `i` holds *when it is called*, not when it was created.

By the time the loop ends, `i` has been incremented to `3` — the value that failed the `i < 3` test and stopped the loop. So every closure, reading the one shared `i` after the loop, sees `3`. There is only ever one `i`, and it ends at `3`.

```quiz
id: lt-why-three
question: "Why do all three closures built with `var i` print `3`?"
options:
  - text: "`var i` is one function-scoped binding shared by every closure; after the loop it holds `3`, and each closure reads that same variable"
    correct: true
  - "Each closure captured a copy of `i` that happened to be `3`"
  - "`push` stored the same function three times"
  - "Arrow functions cannot capture loop variables"
explain: "A `var` in a `for` header is a single binding for the whole loop, not one per iteration. All the closures reference that one `i`, which ends at `3`. Closures read the live value when called, so all three print `3`."
```

## The fix: let, bound per iteration

Change one word. A `let` in a `for` header is bound **fresh on each iteration** — the language copies the value into a new binding every pass, so each closure captures a different `i`:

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

Now there are three separate `i` bindings — one per iteration — and each closure closed over its own. `fns[0]` captured the iteration where `i` was `0`, `fns[1]` where it was `1`, and so on. This per-iteration binding is a specific, deliberate feature of `let` in a `for` loop, and it is the whole reason the bug disappears. The rule from the first lesson holds here with teeth: prefer `let` and `const`, and the single most common closure bug never happens to you.

```quiz
id: lt-let-fix
question: "How does changing `var i` to `let i` fix the loop-closure bug?"
options:
  - text: "`let` in a `for` header is bound fresh each iteration, so each closure captures its own separate `i`"
    correct: true
  - "`let` makes the closures capture a snapshot instead of a reference"
  - "`let` runs the loop body in a separate thread"
  - "`let` disables closures inside the loop"
explain: "A `for` header's `let` creates a new binding every iteration. Each closure closes over the binding that existed on its pass, so they hold `0`, `1`, `2` — distinct variables, not one shared `var`."
```

## Reading old code: the IIFE workaround

Before `let` existed, the fix was to introduce a fresh scope by hand on each iteration with an immediately-invoked function — passing `i` in as an argument so the inner function closed over the *parameter*, a new variable each call:

```console
for (var i = 0; i < 3; i++) {
  (function (captured) {
    fns.push(() => captured)
  })(i)
}
```

Each turn of the loop calls the function with the current `i`; its parameter `captured` is a brand-new binding, so the arrow closes over a distinct value. You will see this pattern in pre-2015 code and should recognize it, but you should not write it — `let` does the same thing in one word. The immediately-invoked function itself is the subject of the next lesson in this module, on IIFE and module scope.

```mistakes
- **Using `var` in a loop that builds closures.** The one shared binding is the bug. Use `let`, which is bound per iteration.
- **Thinking `push` stored the same function by mistake.** The three functions are distinct; they just all close over the same `var i`. Swapping to `let` fixes it without touching `push`.
- **Expecting the closure to remember the value at creation time.** It reads the live variable when called. With `var`, that value is the loop's final `3`.
- **Writing the IIFE workaround in new code.** It works, but `let` is the modern one-word fix. Keep the IIFE only for understanding old code.
```

## Practice

```task
id: lt-reproduce
title: Reproduce the trap
goal: |
  Work in `~/lab/closures-and-scope/loop-trap`. Write `broken.ts` that builds an array of three functions in a `for` loop using **`var`** as the loop variable, where each function returns the loop variable. Print the result of calling the first, second, and third function.

  Because `var` is shared, the output must be the final value three times:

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
  Still in `~/lab/closures-and-scope/loop-trap`, write `fixed.ts` identical to the broken version but using **`let`** as the loop variable. Print the first, second, and third function's result.

  With each iteration bound fresh, the output must be:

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
