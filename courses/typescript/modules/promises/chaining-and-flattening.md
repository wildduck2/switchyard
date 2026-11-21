---
id: chaining-and-flattening
title: "Chaining and flattening"
summary: "Every `.then` returns a new promise, so promises chain, and whatever a `.then` callback returns becomes the value passed to the next `.then`. The rule that keeps chains readable is flattening. When a callback returns a promise, the chain waits for it and passes on the inner value, never a promise wrapped in a promise. This lesson chains a few steps, shows the flattening rule, shows the nesting trap and the bug of a forgotten `return`, and proves that one rejection skips straight to the next `.catch`."
minutes: 26
objectives:
  - "Chain `.then` calls, passing the return value of each callback to the next"
  - "Flatten a returned promise so the chain waits for its value"
  - "Avoid the nesting trap by returning instead of nesting `.then`"
  - "Recognize the forgotten `return` that passes `undefined` down the chain"
  - "See a rejection or thrown error skip to the next `.catch`"
sources:
  - title: "MDN: Using Promises (Chaining)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#chaining
  - title: "MDN: Promise.prototype.then()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then
  - title: "MDN: Using Promises (Nesting)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#nesting
resources:
  - title: "MDN: Promise.resolve()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/resolve
    kind: docs
    note: "How resolving with a promise works. A promise resolved with another promise, or any thenable, follows that one's final state, and returning a promise from a `.then` callback works the same way."
  - title: "MDN: Using Promises (Chaining after a catch)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#chaining_after_a_catch
    kind: reference
    note: "How errors move through a chain. A rejection passes every `.then` until a `.catch` handles it, and after that the chain continues as fulfilled."
---

## Each `then` returns a new promise

`.then` does more than consume a value. It returns a new promise whose fulfilled value is whatever its callback returned. That is what lets you line up steps, each changing the value for the next:

```console runnable
$ mkdir -p ~/lab/promises/chain

$ cd ~/lab/promises/chain

$ cat > chain.ts <<'EOF'
Promise.resolve(2)
  .then((n) => n * 10)
  .then((n) => n + 1)
  .then((n) => console.log("chained:", n))

Promise.resolve(5)
  .then((n) => Promise.resolve(n * 2))
  .then((n) => console.log("flattened:", n))
EOF

$ node chain.ts
chained: 21
flattened: 10
```

The first chain starts at `2`. The first `.then` returns `2 * 10`, so the next receives `20`. That one returns `20 + 1`, so the last receives `21` and prints `chained: 21`. The return value of each callback flows into the next `.then`, like a pipeline.

The second chain shows the rule that matters most. The callback returns `Promise.resolve(n * 2)`, a promise, not a number. You might expect the next `.then` to receive a `Promise<number>` that it has to unwrap. It does not. The chain *flattens*. When a `.then` callback returns a promise, the chain waits for that promise to settle and passes on its inner value. So the final `.then` receives `10`, a plain number, and the compiler types its `n` as `number` too. This is why asynchronous steps combine cleanly, because returning a promise inside a chain never leaves you holding a promise of a promise.

```quiz
id: cf-flatten
question: "A `.then` callback returns `Promise.resolve(10)`. What does the next `.then` in the chain receive?"
options:
  - text: "`10`, because the chain waits for the returned promise and passes on its inner value"
    correct: true
  - "`Promise { 10 }`, because a returned value is wrapped as it is"
  - "`undefined`, because promises cannot be returned from `.then`"
  - "A `Promise<Promise<number>>`, because each `.then` adds one more layer"
explain: "Returning a promise from a `.then` callback flattens the chain. The chain follows that promise, and the next `.then` receives its resolved value, never a nested promise. That is why asynchronous steps chain without unwrapping by hand."
```

## The nesting trap and the forgotten return

Because the chain flattens returned promises, you almost never need to nest `.then` calls inside one another. Nesting builds a pyramid that drifts to the right and is hard to read and easy to get wrong, while returning keeps the chain flat. The worst form of the bug is forgetting the `return` entirely:

```console runnable
$ cat > trap.ts <<'EOF'
Promise.resolve(1)
  .then((n) => {
    n + 1
  })
  .then((n) => console.log("forgot return:", n))
EOF

$ node trap.ts
forgot return: undefined
```

The first callback computes `n + 1`, but its body has braces and no `return`, so the result is thrown away. A callback that returns nothing fulfills its promise with `undefined`, so the next `.then` receives `undefined`. There is no error at runtime. The chain runs and the value is lost without a trace. The compiler does not catch it either, because it types the next `n` as `void` and `console.log` accepts that. When a value disappears partway down a chain, a missing `return` in an arrow body with braces is the first thing to check. An arrow with no braces, such as `(n) => n + 1`, returns its expression automatically, which is why the chains in the previous example worked.

```quiz
id: cf-return
question: "Why does the second `.then` receive `undefined` in the program above?"
options:
  - text: "The first callback has a body in braces with no `return`, so its promise fulfills with `undefined`"
    correct: true
  - "`n + 1` is not a valid expression in a promise callback, so it evaluates to `undefined`"
  - "The missing semicolon broke the chain, so the value was dropped"
  - "`Promise.resolve(1)` resolves to `undefined`, because `resolve` ignores numbers"
explain: "An arrow body in braces, `{ n + 1 }`, computes the value but returns nothing, so the callback returns `undefined` and the next `.then` gets `undefined`. Removing the braces or adding `return` fixes it."
```

## Errors fall through to `catch`

A chain has one error path. If any promise rejects, or any `.then` callback throws, the chain skips every following `.then` and runs the next `.catch`:

```console runnable
$ cat > propagate.ts <<'EOF'
Promise.resolve(10)
  .then((n) => {
    if (n > 5) throw new Error("too big")
    return n
  })
  .then((n) => console.log("got:", n))
  .catch((e) => console.log("caught:", e.message))
EOF

$ node propagate.ts
caught: too big
```

The first callback throws because `10 > 5`. The middle `.then`, the one that would print `got:`, is skipped entirely, and control jumps to the `.catch`, which prints `caught: too big`. So one `.catch` at the end of a chain handles a failure from any step above it, the same way a single `try` and `catch` wraps a block of synchronous statements. Because `.catch` also returns a promise, the chain can continue after it as fulfilled, so handling the error recovers the chain.

```mistakes
- **Nesting `.then` inside `.then`.** The flattening rule means you can return a promise and keep the chain flat. Nesting brings back the pyramid of callbacks that promises were meant to remove.
- **Forgetting `return` in a callback with braces.** `(n) => { doThing(n) }` returns `undefined`. Either remove the braces or add `return`, or the next step gets nothing.
- **Putting a `.catch` only near the start.** A `.catch` handles rejections from the steps above it only. Put it at the end of the chain so that it covers every step.
- **Thinking a returned promise needs unwrapping by hand.** It does not, because the chain waits for it and passes on the inner value. Do not call `.then` on it yourself inside the callback.
```

## Practice

```task
id: cf-pipeline
title: Build a three-step chain
goal: |
  Work in `~/lab/promises/chain`. Write `steps.ts` with one chain that starts from `Promise.resolve(3)` and has three `.then` steps:

  - The first doubles the number.
  - The second adds `4`.
  - The third prints `result:` followed by the number.

  Use arrows with no braces for the first two steps, so that they return their values automatically. The output of `node steps.ts` must be exactly:

  ```
  result: 10
  ```
setup: |
  mkdir -p /home/learner/lab/promises/chain
hints:
  - 'Start with `Promise.resolve(3)`.'
  - 'Double with `.then((n) => n * 2)`, and then add with `.then((n) => n + 4)`.'
  - 'Finish with `.then((n) => console.log("result:", n))`.'
checks:
  - name: The chain doubles, adds and prints
    run: cd /home/learner/lab/promises/chain && node steps.ts
    expect: 'result: 10'
solution: |
  cd ~/lab/promises/chain
  cat > steps.ts <<'EOF'
  Promise.resolve(3)
    .then((n) => n * 2)
    .then((n) => n + 4)
    .then((n) => console.log("result:", n))
  EOF
  node steps.ts
```

```task
id: cf-recover
title: Catch a thrown error mid-chain
goal: |
  Work in `~/lab/promises/chain`. Write `guard.ts` with one chain that starts from `Promise.resolve(-1)` and has three steps:

  - A `.then` that throws `new Error("negative")` when the number is below zero and returns it otherwise.
  - A `.then` that prints `ok:` followed by the number.
  - A `.catch` that prints `caught:` followed by the error message.

  The output of `node guard.ts` must be exactly:

  ```
  caught: negative
  ```
setup: |
  mkdir -p /home/learner/lab/promises/chain
hints:
  - 'In the first `.then`, use a body in braces with `if (n < 0) throw new Error("negative")` and then `return n`.'
  - 'The `ok:` log is skipped because the throw jumps to `.catch`.'
  - 'End with `.catch((e) => console.log("caught:", e.message))`.'
checks:
  - name: The throw skips the next then and lands in catch
    run: cd /home/learner/lab/promises/chain && node guard.ts
    expect: 'caught: negative'
solution: |
  cd ~/lab/promises/chain
  cat > guard.ts <<'EOF'
  Promise.resolve(-1)
    .then((n) => {
      if (n < 0) throw new Error("negative")
      return n
    })
    .then((n) => console.log("ok:", n))
    .catch((e) => console.log("caught:", e.message))
  EOF
  node guard.ts
```
