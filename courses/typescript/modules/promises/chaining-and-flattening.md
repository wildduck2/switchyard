---
id: chaining-and-flattening
title: "Chaining and flattening"
summary: "Every `.then` returns a new promise, so promises chain: whatever a `.then` callback returns becomes the fulfilled value handed to the next `.then`. The one rule that makes chains readable is flattening — when a callback returns a promise, the chain waits for it and passes on the inner value, never a promise wrapped in a promise. This lesson chains a few steps, shows the flattening rule, demonstrates the classic nesting trap and the forgotten-`return` bug, and proves that one rejection skips straight to the next `.catch`."
minutes: 26
objectives:
  - "Chain `.then` calls, passing each callback's return to the next"
  - "Flatten a returned promise so the chain waits for its value"
  - "Avoid the nesting trap by returning instead of nesting `.then`"
  - "Recognize the forgotten-`return` bug that yields `undefined` downstream"
  - "See a rejection or thrown error skip to the next `.catch`"
sources:
  - title: "MDN: Using promises — Chaining"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#chaining
  - title: "MDN: Promise.prototype.then()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then
  - title: "MDN: Using promises — Nesting"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#nesting
resources:
  - title: "MDN: Promise.resolve()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/resolve
    kind: docs
    note: "`Promise.resolve(x)` is how the flattening rule is defined: resolving with a thenable adopts its eventual state. Returning a promise from `.then` does the same thing."
  - title: "MDN: Using promises — Chaining after a catch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#chaining_after_a_catch
    kind: reference
    note: "Where error flow in a chain is laid out: a rejection travels down past every `.then` until a `.catch` handles it, after which the chain continues fulfilled."
---

## Each then returns a new promise

`.then` does not just consume a value — it returns a **new promise** whose fulfilled value is whatever its callback returned. That is what lets you line up steps, each transforming the value for the next:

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

The first chain starts at `2`. The first `.then` returns `2 * 10`, so the next receives `20`; it returns `20 + 1`, so the last receives `21`. Each callback's return value flows into the next `.then` — a pipeline.

The second chain shows the rule that matters most. The callback returns `Promise.resolve(n * 2)` — a **promise**, not a number. You might expect the next `.then` to receive a `Promise<number>` and have to unwrap it. It does not. The chain **flattens**: when a `.then` callback returns a promise, the chain waits for that promise to settle and passes its *inner* value on. So the final `.then` receives `10`, a plain number. This is why asynchronous steps compose cleanly — returning a promise from inside a chain never leaves you holding a promise of a promise.

```quiz
id: cf-flatten
question: "A `.then` callback returns `Promise.resolve(10)`. What does the next `.then` in the chain receive?"
options:
  - text: "`10` — the chain waits for the returned promise and passes on its inner value"
    correct: true
  - "`Promise { 10 }` — a promise wrapping the value"
  - "`undefined` — promises cannot be returned from `.then`"
  - "`Promise<Promise<number>>` — a doubly-nested promise"
explain: "Returning a promise from a `.then` callback flattens: the chain adopts that promise and the next `.then` receives its resolved value, never a nested promise. This is what makes asynchronous steps chain without unwrapping by hand."
```

## The nesting trap and the forgotten return

Because the chain flattens returned promises, you almost never need to nest `.then` calls inside one another. Nesting builds a rightward pyramid that is hard to read and easy to get wrong; returning keeps the chain flat. The sharpest version of the bug is forgetting the `return` entirely:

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

The first callback computes `n + 1` but — with curly braces and no `return` — throws the result away. A callback that returns nothing fulfils its promise with `undefined`, so the next `.then` receives `undefined`. There is no error; the chain runs happily and the value is silently gone. When a value vanishes partway down a chain, a missing `return` in a braced arrow body is the first thing to check. (An arrow with no braces — `(n) => n + 1` — returns automatically, which is why the chains in the previous example worked.)

```quiz
id: cf-return
question: "Why does the second `.then` receive `undefined` in the program above?"
options:
  - text: "The first callback has a braced body with no `return`, so its promise fulfils with `undefined`"
    correct: true
  - "`n + 1` is not a valid expression in a promise"
  - "The chain was broken by the missing semicolon"
  - "`Promise.resolve(1)` resolves to `undefined`"
explain: "A braced arrow body `{ n + 1 }` computes the value but returns nothing, so the callback returns `undefined` and the next `.then` gets `undefined`. Dropping the braces, or adding `return`, fixes it."
```

## Errors fall through to catch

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

The first callback throws because `10 > 5`. The middle `.then` — the one that would log `"got:"` — is **skipped entirely**, and control jumps to the `.catch`, which prints `caught: too big`. One `.catch` at the end of a chain therefore handles a failure from any step above it, the same way a single `try`/`catch` wraps a block of synchronous statements. (And because `.catch` itself returns a promise, the chain can keep going fulfilled after it — handling the error recovers the chain.)

```mistakes
- **Nesting `.then` inside `.then`.** The flattening rule means you can return a promise and keep the chain flat. Nesting rebuilds the callback pyramid promises were meant to remove.
- **Forgetting `return` in a braced callback.** `(n) => { doThing(n) }` returns `undefined`. Either drop the braces or add `return`, or the next step gets nothing.
- **Putting a `.catch` only at the top.** A `.catch` handles rejections from steps *above* it. Put it at the end of the chain so it covers every step.
- **Thinking a returned promise needs manual unwrapping.** It does not — the chain waits for it and hands on the inner value. Do not call `.then` on it yourself inside the callback.
```

## Practice

```task
id: cf-pipeline
title: Build a three-step chain
goal: |
  Work in `~/lab/promises/chain`. Write `steps.ts` that starts from `Promise.resolve(3)` and chains three `.then` steps: double the number, then add `4`, then log it as `result: ...`. Use arrow callbacks with no braces for the transforming steps so they return automatically.

  The output must be exactly:

  ```
  result: 10
  ```
setup: |
  mkdir -p /home/learner/lab/promises/chain
hints:
  - 'Start with `Promise.resolve(3)`.'
  - 'Double with `.then((n) => n * 2)`, then `.then((n) => n + 4)`.'
  - 'Finish with `.then((n) => console.log("result:", n))`.'
checks:
  - name: The chain doubles, adds and logs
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
  Still in `~/lab/promises/chain`, write `guard.ts` that starts from `Promise.resolve(-1)`, then in a `.then` throws `new Error("negative")` when the number is below zero (otherwise returns it), then has a `.then` that logs `ok: ...`, and finally a `.catch` that logs `caught: ...` with the error message.

  The output must be exactly:

  ```
  caught: negative
  ```
setup: |
  mkdir -p /home/learner/lab/promises/chain
hints:
  - 'In the first `.then`, use a braced body: `if (n < 0) throw new Error("negative"); return n`.'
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
