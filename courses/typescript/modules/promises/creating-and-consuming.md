---
id: creating-and-consuming
title: "Creating and consuming"
summary: "You build a promise by hand with `new Promise((resolve, reject) => ...)`, where the executor function you pass runs at once and calls `resolve` on success or `reject` on failure. You consume the result with three methods, `.then` for the fulfilled value, `.catch` for the rejection reason and `.finally` for cleanup that must run either way. This lesson writes one of each, shows that the executor runs synchronously the moment the promise is created and shows how `.then`, `.catch` and `.finally` chain together."
minutes: 26
objectives:
  - "Create a promise with `new Promise` and an executor that calls `resolve` or `reject`"
  - "See that the executor body runs synchronously, at creation time"
  - "Consume a fulfilled value with `.then`"
  - "Handle a rejection with `.catch`"
  - "Run cleanup on both paths with `.finally`"
sources:
  - title: "MDN: Promise() Constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/Promise
  - title: "MDN: Promise.prototype.then()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then
  - title: "MDN: Promise.prototype.finally()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/finally
resources:
  - title: "MDN: Promise.prototype.catch()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/catch
    kind: docs
    note: "The reference for `.catch(fn)`, which is a shortcut for `.then(undefined, fn)`, a rejection handler with a clearer name."
  - title: "MDN: Using Promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
    kind: reference
    note: "The guide's examples of building and consuming promises. Its error handling section puts one `.catch` at the end of a chain instead of a failure callback at every step."
---

## The executor

To make a promise of your own, call `new Promise` and pass it one function, the *executor*. The executor receives two callbacks that the runtime creates for you, by convention named `resolve` and `reject`. You run whatever work you need and then call `resolve(value)` to fulfill the promise or `reject(reason)` to reject it:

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

The first promise calls `resolve(42)`, so it fulfills with `42` and its `.then` callback receives it. The second calls `reject(new Error("no good"))`, so it rejects, and its `.catch` callback receives the error. The type argument in `Promise<number>` says what the fulfilled value is, and `resolve` accepts only a `number`, so `resolve("s")` would be `TS2345`. The reason passed to `reject` is by convention an `Error`, but the type system does not require that. In a `.catch` callback the reason is typed `any`, not `unknown`, so `err.message` compiles without any check. That is less safe than the `unknown` catch variable that [[errors-and-result-types]] covers, and a rejection with a string would print `undefined` here.

One thing surprises people. The executor runs synchronously, at the moment you call `new Promise`, not later. Watch where `inside executor` prints:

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

`inside executor` prints between `before` and `after`, because the executor body ran at once, as part of creating the promise. What is deferred is not the executor but the `.then` callback, which waits for the promise to settle and then runs as a microtask. A common bug is to put slow synchronous work directly in an executor and expect it to run in the background. It does not, and it blocks the program right there.

```quiz
id: cc-executor-timing
question: "When does the executor function passed to `new Promise(...)` run?"
options:
  - text: "At once and synchronously, as part of the `new Promise` call"
    correct: true
  - "Later, as a microtask after the current code finishes, because promise work is always deferred"
  - "Only once something calls `.then` on the promise, because a promise is lazy"
  - "On the next timer tick, because the runtime schedules it like `setTimeout`"
explain: "The executor runs synchronously the moment the promise is constructed. Only the callbacks you attach with `.then` and `.catch` are deferred, as microtasks. Blocking work in an executor blocks at once and does not move off the main thread."
```

## `then`, `catch` and `finally`

Three methods consume a promise, and each returns a new promise so that they can be chained:

- `.then(onFulfilled)` runs its callback with the value when the promise fulfills.
- `.catch(onRejected)` runs its callback with the reason when the promise rejects. It is a shortcut for `.then(undefined, onRejected)`.
- `.finally(onSettled)` runs its callback with no argument when the promise settles either way. It is for cleanup, such as closing a connection or hiding a spinner, that must happen whether the work succeeded or failed.

This helper returns a promise, which lets you take both paths and see `.finally` run on each:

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

The successful promise takes the `.then` branch, and its `.catch` is skipped because nothing rejected. The failing one skips `.then` and lands in `.catch`, and both reach `.finally`. `.finally` gets no argument, so it does not depend on whether the promise succeeded, and that makes it the right place for cleanup. The two `finally` lines print after the `then` and `catch` lines, because each `.finally` is one more microtask further down its chain.

```quiz
id: cc-finally
question: "What is `.finally(fn)` for, and what does `fn` receive?"
options:
  - text: "Cleanup that must run whether the promise fulfilled or rejected, and `fn` receives no argument"
    correct: true
  - "Handling only the fulfilled value, so `fn` receives the value"
  - "Handling only rejections, so `fn` receives the error"
  - "Changing the value before the next `.then`, so `fn` receives and returns the value"
explain: "`.finally` runs on both paths and is passed nothing, so it cannot see the value or the reason. It is for cleanup that should happen either way, not for reading or changing the result."
```

```mistakes
- **Putting blocking work in the executor and expecting it to run later.** The executor is synchronous, so slow work there blocks the thread at once.
- **Forgetting that `resolve` and `reject` settle only once.** After the first call, the others are ignored, with no error.
- **Using `.finally` to change the value.** It cannot. Its callback gets no argument, and its return value does not replace the result. Only a throw or a rejected promise from the callback changes the outcome, by rejecting the chain. Use `.then` to change the value.
- **Relying on a second argument to `.then` for errors.** `.then(onOk, onErr)` does not catch an error thrown inside `onOk`, and a `.catch` at the end does. Put `.catch` at the end.
```

## Practice

```task
id: cc-build
title: Build and consume a promise
goal: |
  Work in `~/lab/promises/consume`. Write `divide.ts` with three parts:

  - A function `divide(a: number, b: number): Promise<number>` whose promise rejects with `new Error("divide by zero")` when `b` is `0` and resolves with `a / b` otherwise.
  - A call `divide(10, 2)` whose `.then` callback prints `result:` followed by the value.
  - A call `divide(1, 0)` whose `.catch` callback prints `error:` followed by the message.

  The output of `node divide.ts` must be exactly:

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
  - name: It resolves the good call and rejects the division by zero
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
  Work in `~/lab/promises/consume`. Write `cleanup.ts` with three parts:

  - A function `task(ok: boolean): Promise<string>` whose promise resolves with `"ok"` when `ok` is `true` and rejects with `new Error("bad")` otherwise.
  - A call `task(true)` with a `.then` callback that prints `value:` followed by the value, and a `.finally` callback that prints `done`.
  - A call `task(false)` with a `.catch` callback that prints `error:` followed by the message, and a `.finally` callback that prints `done`.

  The output of `node cleanup.ts` must be exactly:

  ```
  value: ok
  error: bad
  done
  done
  ```
setup: |
  mkdir -p /home/learner/lab/promises/consume
hints:
  - 'Give the `true` call a `.then`, the `false` call a `.catch` and both a `.finally`.'
  - 'The two `done` lines come from the two `.finally` callbacks and print after the `then` and `catch` lines.'
  - 'Return `new Promise<string>(...)` and call `resolve` or `reject` inside it.'
checks:
  - name: finally runs on both the success path and the failure path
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
