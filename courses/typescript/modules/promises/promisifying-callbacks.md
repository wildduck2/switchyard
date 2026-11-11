---
id: promisifying-callbacks
title: "Promisifying callbacks"
summary: "Plenty of older APIs — much of Node's standard library included — report their results through an error-first callback, `(err, value) => ...`, instead of returning a promise. You bring those into the promise world by wrapping them: return a `new Promise` and call `resolve` or `reject` from inside the callback. This lesson wraps a callback API by hand, shows both the success and failure paths, and then reaches for `util.promisify`, the built-in that does the same wrapping for any error-first function."
minutes: 25
objectives:
  - "Recognize the error-first callback convention `(err, value)`"
  - "Wrap a callback API in a promise with `resolve`/`reject`"
  - "Route the callback's error to `reject` and its value to `resolve`"
  - "Use `util.promisify` to wrap an error-first function automatically"
  - "Explain why promisifying is worth it: chaining over nesting"
sources:
  - title: "MDN: Using promises — Composition"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#composition
  - title: "Node.js: util.promisify(original)"
    url: https://nodejs.org/api/util.html#utilpromisifyoriginal
  - title: "MDN: Promise() constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/Promise
resources:
  - title: "Node.js: Asynchronous programming — callbacks"
    url: https://nodejs.org/en/learn/asynchronous-work/javascript-asynchronous-programming-and-callbacks
    kind: docs
    note: "The error-first callback convention this lesson wraps: the callback's first argument is an error or `null`, the value comes second. Node's older APIs are built on it."
  - title: "MDN: Promise.prototype.then() — return value"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then#return_value
    kind: reference
    note: "Why a wrapped callback composes: the promise it returns chains like any other, so a callback API becomes one step in a flat `.then` pipeline."
---

## The error-first callback

Before promises were common, asynchronous functions reported their results by calling a function you passed in — a **callback**. Node settled on one convention for these: the callback's first argument is an error (or `null` if all went well), and the value comes second. You will still meet this shape everywhere in older code and in parts of Node's own standard library:

```text
readConfig("app", (err, value) => {
  if (err) { /* handle failure */ }
  else { /* use value */ }
})
```

Callbacks work, but they do not **compose**. Chain three of them and you get a rightward pyramid — the "callback hell" promises were invented to flatten. The fix is to wrap the callback API so it returns a promise instead.

## Wrapping by hand

To promisify a callback function, return a `new Promise` and call the API from inside the executor. In the callback, send the error to `reject` and the value to `resolve`:

```console runnable
$ mkdir -p ~/lab/promises/wrap

$ cd ~/lab/promises/wrap

$ cat > promisify.ts <<'EOF'
function readConfig(
  name: string,
  cb: (err: Error | null, value?: string) => void,
): void {
  setTimeout(() => {
    if (name === "missing") cb(new Error("not found"))
    else cb(null, "config:" + name)
  }, 10)
}

function readConfigAsync(name: string): Promise<string> {
  return new Promise((resolve, reject) => {
    readConfig(name, (err, value) => {
      if (err) reject(err)
      else resolve(value as string)
    })
  })
}

readConfigAsync("app")
  .then((v) => console.log("got:", v))
  .catch((e) => console.log("error:", e.message))

readConfigAsync("missing")
  .then((v) => console.log("got:", v))
  .catch((e) => console.log("error:", e.message))
EOF

$ node promisify.ts
got: config:app
error: not found
```

`readConfig` is the old-style API: it takes a callback and never returns a promise. `readConfigAsync` wraps it. Inside the executor it calls `readConfig` with a callback that does one thing — if there is an `err`, `reject(err)`; otherwise `resolve(value)`. Now the caller gets a `Promise<string>` it can `.then` and `.catch` like any other. The `"app"` call resolves to `config:app`; the `"missing"` call rejects, and its message reaches `.catch`. The annotated return type `Promise<string>` is what makes the wrapper pleasant to use downstream.

```quiz
id: pc-wrap
question: "When promisifying an error-first callback, where do the callback's two arguments go?"
options:
  - text: "`err` goes to `reject`, `value` goes to `resolve`"
    correct: true
  - "`err` goes to `resolve`, `value` goes to `reject`"
  - "Both go to `resolve` as a pair"
  - "`err` is ignored and `value` goes to `resolve`"
explain: "The whole point of the wrapper is to translate the callback convention into the promise convention: an error means failure, so it rejects; a value means success, so it resolves. Ignoring `err` would swallow failures."
```

## util.promisify does it for you

Wrapping by hand is worth understanding, but you rarely need to. Node ships `util.promisify`, which takes any function following the error-first convention and returns a promise-returning version automatically:

```console runnable
$ cat > auto.ts <<'EOF'
import { promisify } from "node:util"

function lookup(
  id: number,
  cb: (err: Error | null, value?: string) => void,
): void {
  setTimeout(() => cb(null, "row-" + id), 10)
}

const lookupAsync = promisify(lookup)

lookupAsync(7).then((row) => console.log("row:", row))
EOF

$ node auto.ts
row: row-7
```

`promisify(lookup)` returns a new function that takes the original's non-callback arguments (`id`) and returns a `Promise`. It strips the callback for you and wires `err`/`value` to `reject`/`resolve` exactly as the hand-written wrapper did. For Node's own callback APIs, the promise-based versions are usually offered directly too (`fs.promises`, for instance), so reach for those first and keep `util.promisify` for third-party callback code.

```quiz
id: pc-promisify
question: "What does `util.promisify(fn)` return?"
options:
  - text: "A new function that returns a `Promise`, wrapping `fn`'s error-first callback for you"
    correct: true
  - "A promise that is already resolved with `fn`'s result"
  - "The same function `fn`, unchanged"
  - "A function that runs `fn` synchronously and returns its value"
explain: "`util.promisify` returns a wrapper *function*. Call it with the original arguments (minus the callback) and it hands back a promise that settles from the callback's `err`/`value`. It does the by-hand wrapping automatically for error-first functions."
```

```mistakes
- **Forgetting to reject on error.** If the callback's `err` is ignored, failures silently resolve (often with `undefined`). Always `reject(err)` first.
- **Calling `resolve` and `reject` both.** Only the first settles the promise; still, branch with `if (err) ... else ...` so the intent is clear.
- **Promisifying a function that is not error-first.** `util.promisify` assumes the `(err, value)` shape. A callback with a different signature needs a hand-written wrapper.
- **Wrapping an API that already returns a promise.** Many modern APIs do. Wrapping one in `new Promise` again is the "explicit promise construction antipattern" — just use the promise it already gives you.
```

## Practice

```task
id: pc-delay
title: Promisify a delay callback
goal: |
  Work in `~/lab/promises/wrap`. Write `delay.ts` with a callback-style function `waitThen(ms: number, cb: (err: Error | null, value?: string) => void)` that uses `setTimeout` to call back after `ms` with `(null, "waited " + ms)`. Wrap it in `delayAsync(ms: number): Promise<string>`, then call `delayAsync(5)` and log the resolved value as `done: ...`.

  The output must be exactly:

  ```
  done: waited 5
  ```
setup: |
  mkdir -p /home/learner/lab/promises/wrap
hints:
  - 'In `waitThen`, call `setTimeout(() => cb(null, "waited " + ms), ms)`.'
  - 'In `delayAsync`, `return new Promise((resolve, reject) => waitThen(ms, (err, value) => err ? reject(err) : resolve(value as string)))`.'
  - 'Consume with `.then((v) => console.log("done:", v))`.'
checks:
  - name: The wrapped callback resolves with the delay message
    run: cd /home/learner/lab/promises/wrap && node delay.ts
    expect: 'done: waited 5'
solution: |
  cd ~/lab/promises/wrap
  cat > delay.ts <<'EOF'
  function waitThen(
    ms: number,
    cb: (err: Error | null, value?: string) => void,
  ): void {
    setTimeout(() => cb(null, "waited " + ms), ms)
  }

  function delayAsync(ms: number): Promise<string> {
    return new Promise((resolve, reject) => {
      waitThen(ms, (err, value) => {
        if (err) reject(err)
        else resolve(value as string)
      })
    })
  }

  delayAsync(5).then((v) => console.log("done:", v))
  EOF
  node delay.ts
```

```task
id: pc-reject
title: Route a callback error to reject
goal: |
  Still in `~/lab/promises/wrap`, write `load.ts` with a callback function `load(name: string, cb: (err: Error | null, value?: string) => void)` that calls back with `new Error("not found")` when `name` is `"ghost"` and otherwise `(null, "data:" + name)`. Wrap it in `loadAsync`, then call it once with `"real"` (log `ok: ...` on success) and once with `"ghost"` (log `fail: ...` with the message on failure).

  The output must be exactly:

  ```
  ok: data:real
  fail: not found
  ```
setup: |
  mkdir -p /home/learner/lab/promises/wrap
hints:
  - 'Inside `load`, branch on `name === "ghost"` to call back with the error.'
  - 'In the wrapper, `if (err) reject(err) else resolve(value as string)`.'
  - 'Give the good call a `.then` and the ghost call a `.catch`.'
checks:
  - name: The wrapper resolves the real load and rejects the ghost
    run: cd /home/learner/lab/promises/wrap && node load.ts
    expect: |
      ok: data:real
      fail: not found
solution: |
  cd ~/lab/promises/wrap
  cat > load.ts <<'EOF'
  function load(
    name: string,
    cb: (err: Error | null, value?: string) => void,
  ): void {
    setTimeout(() => {
      if (name === "ghost") cb(new Error("not found"))
      else cb(null, "data:" + name)
    }, 5)
  }

  function loadAsync(name: string): Promise<string> {
    return new Promise((resolve, reject) => {
      load(name, (err, value) => {
        if (err) reject(err)
        else resolve(value as string)
      })
    })
  }

  loadAsync("real").then((v) => console.log("ok:", v))
  loadAsync("ghost").catch((e) => console.log("fail:", e.message))
  EOF
  node load.ts
```
