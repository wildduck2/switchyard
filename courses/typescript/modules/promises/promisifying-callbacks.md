---
id: promisifying-callbacks
title: "Promisifying callbacks"
summary: "Many older APIs, including much of the Node standard library, report their results through an error-first callback, `(err, value) => ...`, instead of returning a promise. You turn those into promises by wrapping them, which means returning a `new Promise` and calling `resolve` or `reject` from inside the callback. This lesson wraps a callback API by hand, shows both the success path and the failure path and then uses `util.promisify`, the built-in function that does the same wrapping for any error-first function."
minutes: 25
objectives:
  - "Recognize the error-first callback convention `(err, value)`"
  - "Wrap a callback API in a promise with `resolve` and `reject`"
  - "Send the error from the callback to `reject` and its value to `resolve`"
  - "Use `util.promisify` to wrap an error-first function automatically"
  - "Explain why promisifying is worth it, because chains replace nesting"
sources:
  - title: "MDN: Using Promises (Composition)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#composition
  - title: "Node.js: util.promisify(original)"
    url: https://nodejs.org/api/util.html#utilpromisifyoriginal
  - title: "MDN: Promise() Constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/Promise
resources:
  - title: "Node.js Learn: JavaScript Asynchronous Programming and Callbacks"
    url: https://nodejs.org/en/learn/asynchronous-work/javascript-asynchronous-programming-and-callbacks
    kind: docs
    note: "The error-first callback convention that this lesson wraps. The first argument of the callback is an error or `null`, and the value comes second. The older Node APIs are built on it."
  - title: "MDN: Promise.prototype.then() (Return Value)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then#return_value
    kind: reference
    note: "Why a wrapped callback combines well. The promise it returns chains like any other, so a callback API becomes one step in a flat `.then` chain."
---

## The error-first callback

Before promises were common, asynchronous functions reported their results by calling a function you passed in, a *callback*. Node settled on one convention for these. The first argument of the callback is an error, or `null` if all went well, and the value comes second. You still meet this shape in a lot of older code and in parts of the Node standard library:

```text
readConfig("app", (err, value) => {
  if (err) { /* handle failure */ }
  else { /* use value */ }
})
```

Callbacks work, but they do not combine well. Put three of them in sequence and each one sits inside the previous one, in a pyramid that drifts to the right. People call that callback hell, and promises were designed to flatten it. The fix is to wrap the callback API so that it returns a promise instead.

## Wrapping by hand

To promisify a callback function, return a `new Promise` and call the API from inside the executor. In the callback, pass the error to `reject` and the value to `resolve`:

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

`readConfig` is the old-style API. It takes a callback and never returns a promise. `readConfigAsync` wraps it. Inside the executor it calls `readConfig` with a callback that does one thing. If there is an `err`, it calls `reject(err)`, and otherwise it calls `resolve(value)`. Now the caller gets a `Promise<string>` that it can use with `.then` and `.catch` like any other. The `"app"` call resolves to `config:app`, and the `"missing"` call rejects, so its message reaches `.catch`. The `value as string` cast is needed because `value` is optional in the callback type, so the compiler sees `string | undefined` there. The return type `Promise<string>` is what makes the wrapper easy to use in the rest of the program.

```quiz
id: pc-wrap
question: "When you promisify an error-first callback, where do the two arguments of the callback go?"
options:
  - text: "`err` goes to `reject` and `value` goes to `resolve`, because an error means failure and a value means success"
    correct: true
  - "`err` goes to `resolve` and `value` goes to `reject`, because the first argument settles the promise first"
  - "Both go to `resolve` as a pair, because the caller checks the error itself"
  - "`err` is ignored and `value` goes to `resolve`, because a failed call has no value anyway"
explain: "The wrapper translates the callback convention into the promise convention. An error means failure, so the promise rejects, and a value means success, so it resolves. Ignoring `err` would hide failures."
```

## `util.promisify` does it for you

Wrapping by hand is worth understanding, but you rarely need to do it. Node ships `util.promisify`, which takes any function that follows the error-first convention and returns a version that returns a promise:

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
(node:26537) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/promises/wrap/auto.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
row: row-7
```

The first four lines are a warning that Node writes to stderr, and the program prints only `row: row-7`. The `package.json` in `~/lab` has no `type` field, and the `import` line is not valid CommonJS, so Node runs the file again as an ES module and warns that the second parse costs time. A `"type": "module"` field in that `package.json` would remove the warning, and [[typing-node]] covers that field.

`promisify(lookup)` returns a new function that takes the arguments of the original except the callback, here only `id`, and returns a `Promise`. It supplies the callback for you and sends `err` to `reject` and `value` to `resolve`, exactly as the hand-written wrapper did. Most of the callback APIs in Node also come in a version that returns promises, such as `fs.promises`, so use those first and keep `util.promisify` for callback code from other libraries.

```quiz
id: pc-promisify
question: "What does `util.promisify(fn)` return?"
options:
  - text: "A new function that returns a `Promise`, because it wraps the error-first callback of `fn` for you"
    correct: true
  - "A promise that is already resolved with the result of `fn`, because it calls `fn` at once"
  - "The same function `fn`, unchanged, because it only checks that `fn` is error-first"
  - "A function that runs `fn` synchronously and returns its value, because it removes the callback"
explain: "`util.promisify` returns a wrapper function. Call it with the original arguments except the callback, and it returns a promise that settles from the `err` and `value` of the callback. It does the hand-written wrapping automatically for error-first functions."
```

```mistakes
- **Forgetting to reject on error.** If the wrapper ignores `err`, failures resolve without a sound, often with `undefined`. Always check `err` first and call `reject(err)`.
- **Calling both `resolve` and `reject`.** Only the first call settles the promise. Still, branch with `if (err) ... else ...` so that the intent is clear.
- **Promisifying a function that is not error-first.** `util.promisify` assumes the `(err, value)` shape. A callback with a different signature needs a hand-written wrapper.
- **Wrapping an API that already returns a promise.** Many modern APIs do. Wrapping one in another `new Promise` adds code and nothing else, and it is easy to drop a rejection on the way. Use the promise that the API already gives you.
```

## Practice

```task
id: pc-delay
title: Promisify a delay callback
goal: |
  Work in `~/lab/promises/wrap`. Write `delay.ts` with three parts:

  - A callback function `waitThen(ms: number, cb: (err: Error | null, value?: string) => void)` that uses `setTimeout` to call `cb(null, "waited " + ms)` after `ms` milliseconds.
  - A function `delayAsync(ms: number): Promise<string>` that wraps `waitThen` in a promise.
  - A call `delayAsync(5)` whose `.then` callback prints `done:` followed by the value.

  The output of `node delay.ts` must be exactly:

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
  Work in `~/lab/promises/wrap`. Write `load.ts` with four parts:

  - A callback function `load(name: string, cb: (err: Error | null, value?: string) => void)` that calls `cb(new Error("not found"))` when `name` is `"ghost"` and `cb(null, "data:" + name)` otherwise.
  - A function `loadAsync(name: string): Promise<string>` that wraps `load` in a promise.
  - A call `loadAsync("real")` whose `.then` callback prints `ok:` followed by the value.
  - A call `loadAsync("ghost")` whose `.catch` callback prints `fail:` followed by the message.

  The output of `node load.ts` must be exactly:

  ```
  ok: data:real
  fail: not found
  ```
setup: |
  mkdir -p /home/learner/lab/promises/wrap
hints:
  - 'Inside `load`, branch on `name === "ghost"` to call back with the error.'
  - 'In the wrapper, write `if (err) reject(err)` and then `else resolve(value as string)`.'
  - 'Give the `"real"` call a `.then` and the `"ghost"` call a `.catch`.'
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
