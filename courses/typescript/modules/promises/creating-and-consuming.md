---
id: creating-and-consuming
title: "Creating and consuming"
summary: "You build a promise by hand with `new Promise((resolve, reject) => ...)`, where the executor function you pass runs immediately and calls `resolve` on success or `reject` on failure. You consume the result with three methods: `.then` for the fulfilled value, `.catch` for the rejection reason, and `.finally` for cleanup that must run either way. This lesson writes one of each, shows that the executor runs synchronously the instant the promise is created, and lays out how `.then`, `.catch` and `.finally` chain together."
minutes: 26
objectives:
  - "Create a promise with `new Promise` and its `resolve`/`reject` executor"
  - "See that the executor body runs synchronously, at creation time"
  - "Consume a fulfilled value with `.then`"
  - "Handle a rejection with `.catch`"
  - "Run cleanup on both paths with `.finally`"
sources:
  - title: "MDN: Promise() constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/Promise
  - title: "MDN: Promise.prototype.then()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then
  - title: "MDN: Promise.prototype.finally()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/finally
resources:
  - title: "MDN: Promise.prototype.catch()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/catch
    kind: docs
    note: "`.catch(fn)` is exactly `.then(undefined, fn)` — a rejection handler with a clearer name. The reference for the second half of this lesson."
  - title: "MDN: Using promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
    kind: reference
    note: "The guide's worked examples of building and consuming promises, including why you should prefer `.catch` at the end of a chain over a second argument to `.then`."
---

## The executor

To make a promise of your own, call `new Promise` and hand it one function — the **executor**. The executor receives two callbacks the runtime creates for you, conventionally named `resolve` and `reject`. You run whatever work you need, then call `resolve(value)` to fulfil the promise or `reject(reason)` to reject it:

```console runnable
$ mkdir -p ~/lab/promises/consume

$ cd ~/lab/promises/consume

$ cat > executor.ts <<'EOF'
const ok = new Promise<number>((resolve, reject) => {
  resolve(42)
})
ok.then((n) => console.log("fulfilled with", n))

const bad = new Promise<number>((resolve, reject) => {
  reject(new Error("no good"))
})
bad.catch((err) => console.log("rejected with", err.message))
EOF

$ node executor.ts
fulfilled with 42
rejected with no good
```

The first promise calls `resolve(42)`, so it fulfils with `42` and its `.then` receives it. The second calls `reject(new Error("no good"))`, so it rejects, and its `.catch` receives the error. The type argument — `Promise<number>` — says what the fulfilled value is; `resolve` will only accept a `number`. The reason passed to `reject` is conventionally an `Error`, but the type system does not force that (the module [[errors-and-result-types]] looks at why `catch` reasons are hard to type).

One thing surprises people: the executor runs **synchronously**, the instant you call `new Promise`, not later. Watch where `"inside executor"` prints:

```console runnable
$ cat > exec-sync.ts <<'EOF'
console.log("before")
new Promise<void>((resolve) => {
  console.log("inside executor")
  resolve()
})
console.log("after")
EOF

$ node exec-sync.ts
before
inside executor
after
```

`"inside executor"` prints between `"before"` and `"after"` — the executor body ran immediately, in line, as part of creating the promise. What is deferred is not the executor; it is the `.then` callback, which waits for the promise to settle and then runs as a microtask. A common bug is to put slow synchronous work directly in an executor and expect it to run "in the background." It does not — it blocks right there.

```quiz
id: cc-executor-timing
question: "When does the executor function passed to `new Promise(...)` run?"
options:
  - text: "Immediately and synchronously, as part of the `new Promise` call"
    correct: true
  - "Later, as a microtask after the current code finishes"
  - "Only once something calls `.then` on the promise"
  - "On the next timer tick"
explain: "The executor runs synchronously the moment the promise is constructed. Only the reaction callbacks you attach with `.then`/`.catch` are deferred (as microtasks). Putting blocking work in an executor blocks immediately; it does not move the work off the main line."
```

## then, catch and finally

Three methods consume a promise, and each returns a new promise so they can be chained:

- **`.then(onFulfilled)`** runs its callback with the value when the promise fulfils.
- **`.catch(onRejected)`** runs its callback with the reason when the promise rejects. It is shorthand for `.then(undefined, onRejected)`.
- **`.finally(onSettled)`** runs its callback when the promise settles **either way**, with no argument. It is for cleanup — closing a connection, hiding a spinner — that must happen whether the work succeeded or failed.

This promise-returning helper lets us drive both paths and see `.finally` fire on each:

```console runnable
$ cat > finally.ts <<'EOF'
function settle(ok: boolean): Promise<string> {
  return new Promise((resolve, reject) => {
    if (ok) resolve("value")
    else reject(new Error("failure"))
  })
}

settle(true)
  .then((v) => console.log("then:", v))
  .catch((e) => console.log("catch:", e.message))
  .finally(() => console.log("finally ran (success)"))

settle(false)
  .then((v) => console.log("then:", v))
  .catch((e) => console.log("catch:", e.message))
  .finally(() => console.log("finally ran (failure)"))
EOF

$ node finally.ts
then: value
catch: failure
finally ran (success)
finally ran (failure)
```

The successful promise takes the `.then` branch (the `.catch` is skipped because nothing rejected), the failing one skips `.then` and lands in `.catch`, and **both** reach `.finally`. Notice `.finally` gets no argument — it does not know or care whether the promise succeeded, which is exactly what makes it the right place for cleanup. (The two `finally` lines print after both `then`/`catch` lines because each is one more microtask hop down its chain.)

```quiz
id: cc-finally
question: "What is `.finally(fn)` for, and what does `fn` receive?"
options:
  - text: "Cleanup that must run whether the promise fulfilled or rejected; `fn` receives no argument"
    correct: true
  - "Handling only the fulfilled value; `fn` receives the value"
  - "Handling only rejections; `fn` receives the error"
  - "Transforming the value before the next `.then`; `fn` receives and returns the value"
explain: "`.finally` runs on both settle paths and is passed nothing — it cannot see the value or the reason. It is for side-effecting cleanup that should happen either way, not for reading or changing the result."
```

```mistakes
- **Putting blocking work in the executor and expecting it to run later.** The executor is synchronous. Slow work there blocks the thread immediately.
- **Forgetting that `resolve`/`reject` settle only once.** After the first call, the others are ignored — there is no error, they simply do nothing.
- **Using `.finally` to change the value.** It cannot; it gets no argument and its return is ignored for the value. Use `.then` to transform.
- **Relying on a second argument to `.then` for errors.** `.then(onOk, onErr)` will not catch an error thrown *inside* `onOk`; a trailing `.catch` will. Prefer `.catch` at the end.
```

## Practice

```task
id: cc-build
title: Build and consume a promise
goal: |
  Work in `~/lab/promises/consume`. Write `divide.ts` with a function `divide(a: number, b: number): Promise<number>` that returns a promise: it rejects with `new Error("divide by zero")` when `b` is `0`, and otherwise resolves with `a / b`. Then call `divide(10, 2)` and log the result with `.then`, and call `divide(1, 0)` and log the error message with `.catch`.

  The output must be exactly:

  ```
  result: 5
  error: divide by zero
  ```
setup: |
  mkdir -p /home/learner/lab/promises/consume
hints:
  - 'Return `new Promise<number>((resolve, reject) => { ... })`.'
  - 'Reject with `reject(new Error("divide by zero"))` when `b === 0`.'
  - 'Consume with `.then((n) => console.log("result:", n))` and `.catch((e) => console.log("error:", e.message))`.'
checks:
  - name: It resolves the good call and rejects the divide-by-zero
    run: cd /home/learner/lab/promises/consume && node divide.ts
    expect: |
      result: 5
      error: divide by zero
solution: |
  cd ~/lab/promises/consume
  cat > divide.ts <<'EOF'
  function divide(a: number, b: number): Promise<number> {
    return new Promise((resolve, reject) => {
      if (b === 0) reject(new Error("divide by zero"))
      else resolve(a / b)
    })
  }

  divide(10, 2).then((n) => console.log("result:", n))
  divide(1, 0).catch((e) => console.log("error:", e.message))
  EOF
  node divide.ts
```

```task
id: cc-finally-cleanup
title: Clean up with finally on both paths
goal: |
  Still in `~/lab/promises/consume`, write `cleanup.ts` with a function `task(ok: boolean): Promise<string>` that resolves with `"ok"` when `ok` is true and rejects with `new Error("bad")` otherwise. Call it once with `true` and once with `false`; on each, log the value in `.then` as `value: ...`, the message in `.catch` as `error: ...`, and in `.finally` log `done`.

  The output must be exactly:

  ```
  value: ok
  error: bad
  done
  done
  ```
setup: |
  mkdir -p /home/learner/lab/promises/consume
hints:
  - 'Give the true call a `.then`, the false call a `.catch`, and both a `.finally`.'
  - 'The two `done` lines come from the two `.finally` callbacks and print after the then/catch lines.'
  - 'Return `new Promise<string>(...)` and resolve/reject inside it.'
checks:
  - name: finally runs on both the success and failure paths
    run: cd /home/learner/lab/promises/consume && node cleanup.ts
    expect: |
      value: ok
      error: bad
      done
      done
solution: |
  cd ~/lab/promises/consume
  cat > cleanup.ts <<'EOF'
  function task(ok: boolean): Promise<string> {
    return new Promise((resolve, reject) => {
      if (ok) resolve("ok")
      else reject(new Error("bad"))
    })
  }

  task(true)
    .then((v) => console.log("value:", v))
    .finally(() => console.log("done"))
  task(false)
    .catch((e) => console.log("error:", e.message))
    .finally(() => console.log("done"))
  EOF
  node cleanup.ts
```
