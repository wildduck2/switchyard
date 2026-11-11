---
id: error-handling-in-async
title: "Error handling in async code"
summary: "A rejected promise, once awaited, throws at the `await` — so `try`/`catch` around awaited calls handles async failure exactly as it handles synchronous failure, with the same `unknown` catch binding you narrow with `instanceof Error`. The trap is the forgotten `await`: an un-awaited promise does not throw into the surrounding `try`, its rejection escapes as an unhandled rejection, and its value is a `Promise` rather than the result. This lesson catches async errors properly and shows both faces of the missing-await bug — the one the compiler catches and the one it does not."
minutes: 25
objectives:
  - "Catch a rejected `await` with `try`/`catch`"
  - "Narrow the `unknown` catch binding with `instanceof Error`"
  - "Recognise that a forgotten `await` yields a `Promise`, not the value"
  - "See the compiler catch a missing `await` through a type mismatch (`TS2322`)"
  - "Understand that an un-awaited rejection escapes the surrounding `try`"
sources:
  - title: "MDN: try...catch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/try...catch
  - title: "TypeScript 4.4 release notes: useUnknownInCatchVariables"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-4.html
resources:
  - title: "MDN: Error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
    kind: docs
    note: "The Error object you narrow to in a catch block — its `name` and `message` are what you read after `instanceof Error`."
  - title: "Node.js: unhandledRejection event"
    url: https://nodejs.org/api/process.html#event-unhandledrejection
    kind: reference
    note: "What happens to a rejected promise nobody awaited or caught — the escape route a forgotten `await` takes."
---

## try/catch around an await

When a promise rejects, `await` turns that rejection into a thrown error at the point of the `await`. So the ordinary `try`/`catch` you already know catches async failures — no special syntax:

```console runnable
$ mkdir -p ~/lab/async-await-and-concurrency/errors

$ cd ~/lab/async-await-and-concurrency/errors

$ cat > trycatch.ts <<'EOF'
async function loadConfig(): Promise<string> {
  throw new Error("config missing")
}

async function main() {
  try {
    const config = await loadConfig()
    console.log("loaded", config)
  } catch (err) {
    console.log("caught:", (err as Error).message)
  }
}

main()
EOF

$ node trycatch.ts
caught: config missing
```

`loadConfig` throws, which rejects its promise; `await loadConfig()` re-throws that error into `main`, and the `catch` handles it. The `try` block's own `console.log("loaded", ...)` never runs. A thrown error and a rejected promise are the same thing to an awaiting function.

## The catch binding is unknown

Under strict mode the variable in a `catch` is typed `unknown`, because anything can be thrown — an `Error`, a string, or any other value. Reading `.message` off it directly is rejected:

```console runnable
$ cat > bad-catch.ts <<'EOF'
async function risky(): Promise<void> {
  throw new Error("disk full")
}

async function main() {
  try {
    await risky()
  } catch (err) {
    console.log(err.message)
  }
}

main()
EOF

$ tsc --noEmit bad-catch.ts
bad-catch.ts(9,17): error TS18046: 'err' is of type 'unknown'.
```

`TS18046` — `err` is `unknown`, so you must prove what it is before using it. The standard proof is `instanceof Error`, which narrows `err` to `Error` inside the branch, where `.message` is safe:

```console runnable
$ cat > good-catch.ts <<'EOF'
async function risky(): Promise<void> {
  throw new Error("disk full")
}

async function main() {
  try {
    await risky()
  } catch (err) {
    if (err instanceof Error) {
      console.log("failed:", err.message)
    } else {
      console.log("failed with a non-Error:", err)
    }
  }
}

main()
EOF

$ node good-catch.ts
failed: disk full
```

This compiles cleanly and prints `failed: disk full`. The `unknown` binding and the handling of non-`Error` throws are the whole subject of [[errors-and-result-types]]; here the point is only that async errors reach `catch` as ordinary throws, and you narrow them the ordinary way.

```quiz
id: eh-await-throws
question: "A `try` block does `await loadData()`, and `loadData`'s promise rejects. What happens?"
options:
  - text: "The rejection is thrown at the `await`, and the `catch` block handles it"
    correct: true
  - "Nothing — a rejected promise cannot be caught with `try`/`catch`"
  - "The program crashes immediately, before the `catch` runs"
  - "The `catch` runs but `await` returns `undefined`"
explain: "`await` on a rejected promise throws the rejection reason into the surrounding function, so a `try`/`catch` around the `await` catches it just like a synchronous throw. Without the `await`, the rejection would escape the `try` entirely."
```

## The forgotten await

The most common async bug is leaving out `await`. The call still runs, but you get the *promise*, not the value it will produce:

```console runnable
$ cat > promiseval.ts <<'EOF'
async function fetchCount(): Promise<number> {
  return 3
}

async function main() {
  const forgotten = fetchCount()        // no await
  console.log("forgot:", forgotten)
  const awaited = await fetchCount()    // with await
  console.log("awaited:", awaited)
}

main()
EOF

$ node promiseval.ts
forgot: Promise { 3 }
awaited: 3
```

`forgotten` is `Promise { 3 }` — a promise object, printed as such — while `awaited` is the number `3`. If you then use `forgotten` as if it were a number, the behaviour is wrong in ways that are hard to trace: string concatenation gives `[object Promise]`, arithmetic gives `NaN`, and a truthiness check is always `true` because every promise is truthy.

Sometimes the compiler saves you. If the result flows into a spot with a known type, the `Promise<number>` where a `number` is expected is a type error:

```console runnable
$ cat > forgot-type.ts <<'EOF'
async function fetchCount(): Promise<number> {
  return 3
}

async function main() {
  const n: number = fetchCount()
  console.log(n + 1)
}

main()
EOF

$ tsc --noEmit forgot-type.ts
forgot-type.ts(6,9): error TS2322: Type 'Promise<number>' is not assignable to type 'number'.
```

`TS2322` catches it: you promised `n` is a `number`, but `fetchCount()` without `await` is a `Promise<number>`. Add the `await` and the types line up. But the compiler only catches this when there is a type to clash with — assign the result to an inferred `const`, or pass it where a `Promise` or `any` is accepted, and the missing `await` slips through to runtime.

The worse face of the bug is in a `try` block. An un-awaited promise does *not* throw into the surrounding `try`, so its rejection escapes entirely:

```text
async function main() {
  try {
    fail()              // no await — the rejection is NOT caught here
  } catch (err) {
    console.log("caught:", err)   // never runs
  }
}
```

Because nothing awaited `fail()`, the `catch` never sees its rejection; instead the runtime reports an unhandled promise rejection and (in Node) crashes the process. The fix is the one character the bug is missing: `await fail()`, which routes the rejection into the `try`.

```quiz
id: eh-forgot-await
question: "`const n = fetchCount()` is written without `await`, where `fetchCount` returns `Promise<number>`. What is `n`?"
options:
  - text: "A `Promise<number>` — the pending (or settled) promise object, not the number"
    correct: true
  - "The number the promise resolves to"
  - "`undefined` until the promise settles"
  - "A compile error in every case"
explain: "Without `await`, `n` is the promise itself. Using it as a number gives `NaN` or `[object Promise]`. The compiler catches this only when `n` meets a place that expects a `number`; assigned to an inferred `const` and used loosely, it reaches runtime."
```

```mistakes
- **Forgetting `await` before a call whose result you use.** You get the `Promise`, not the value — `NaN` in arithmetic, `[object Promise]` in a string, always-truthy in a condition. Add the `await`.
- **Expecting `try`/`catch` to catch an un-awaited rejection.** The rejection escapes the `try` and becomes an unhandled rejection. Only an awaited (or `.catch()`-ed) promise is caught.
- **Reading `.message` off the catch binding directly.** It is `unknown` under strict. Narrow with `if (err instanceof Error)` first.
- **Returning without awaiting inside a `try`.** `return doWork()` (no `await`) in a `try` lets a rejection escape the block, because the function has already returned the promise. Write `return await doWork()` when you need the `catch` to see the failure.
```

## Practice

```task
id: eh-catch-async
title: Catch an async failure
goal: |
  Work in `~/lab/async-await-and-concurrency/errors`. Write `fetch.ts` with an async function `fetchName(): Promise<string>` that throws `new Error("network down")`, and a `main` that awaits it inside a `try`/`catch`, narrows the caught value with `instanceof Error`, and prints `error: network down`.

  The output must be exactly:

  ```
  error: network down
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/errors
hints:
  - 'Throw inside the async function so its promise rejects.'
  - 'Wrap `await fetchName()` in `try`/`catch`.'
  - 'Guard with `if (err instanceof Error)` before reading `err.message`.'
checks:
  - name: It prints the caught error message
    run: cd /home/learner/lab/async-await-and-concurrency/errors && node fetch.ts
    expect: "error: network down"
  - name: It narrows with instanceof Error
    run: cd /home/learner/lab/async-await-and-concurrency/errors && grep -q 'instanceof Error' fetch.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/errors
  cat > fetch.ts <<'EOF'
  async function fetchName(): Promise<string> {
    throw new Error("network down")
  }

  async function main() {
    try {
      const name = await fetchName()
      console.log("got", name)
    } catch (err) {
      if (err instanceof Error) {
        console.log("error:", err.message)
      }
    }
  }

  main()
  EOF
  node fetch.ts
```

```task
id: eh-missing-await
title: Let the compiler catch a missing await
goal: |
  Still in `~/lab/async-await-and-concurrency/errors`, write `count.ts` in which an async function `getCount(): Promise<number>` returns `10`, and a `main` assigns its result to `const total: number` WITHOUT `await`, then prints `total + 1`.

  Confirm the compiler rejects it with `TS2322` — proof that the missing `await` is a type error here. Run `tsc --noEmit count.ts` and capture the error.
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/errors
hints:
  - 'Annotate the variable `const total: number = getCount()` with no `await`.'
  - 'A `Promise<number>` is not assignable to `number`.'
  - 'The error code is `TS2322`.'
checks:
  - name: The missing await is a TS2322 type error
    run: cd /home/learner/lab/async-await-and-concurrency/errors && tsc --noEmit count.ts 2>&1 | grep -q 'TS2322' && echo found
    expect: found
solution: |
  cd ~/lab/async-await-and-concurrency/errors
  cat > count.ts <<'EOF'
  async function getCount(): Promise<number> {
    return 10
  }

  async function main() {
    const total: number = getCount()
    console.log(total + 1)
  }

  main()
  EOF
  tsc --noEmit count.ts
```
