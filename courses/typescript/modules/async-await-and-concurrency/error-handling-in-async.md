---
id: error-handling-in-async
title: "Error handling in async code"
summary: "A rejected promise, once awaited, throws at the `await`, so `try` and `catch` around awaited calls handle async failure exactly as they handle synchronous failure, with the same `unknown` catch variable that you narrow with `instanceof Error`. The trap is the forgotten `await`. A promise that is not awaited does not throw into the surrounding `try`, its rejection escapes as an unhandled rejection, and its value is a `Promise` instead of the result. This lesson catches async errors properly and shows both sides of the missing `await` bug, the one the compiler catches and the one it does not."
minutes: 25
objectives:
  - "Catch a rejected `await` with `try` and `catch`"
  - "Narrow the `unknown` catch variable with `instanceof Error`"
  - "Recognize that a forgotten `await` gives a `Promise`, not the value"
  - "See the compiler catch a missing `await` through a type mismatch, `TS2322`"
  - "Understand that a rejection that is not awaited escapes the surrounding `try`"
sources:
  - title: "MDN: try...catch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/try...catch
  - title: "TypeScript Release Notes: TypeScript 4.4 (Defaulting to the unknown Type in Catch Variables)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-4.html#defaulting-to-the-unknown-type-in-catch-variables---useunknownincatchvariables
resources:
  - title: "MDN: Error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
    kind: docs
    note: "The `Error` object that you narrow to in a catch block. Its `name` and `message` are what you read after `instanceof Error`."
  - title: "Node.js: Event 'unhandledRejection'"
    url: https://nodejs.org/api/process.html#event-unhandledrejection
    kind: reference
    note: "The event that Node emits for a rejected promise that nobody awaited or caught. With no listener for it, Node ends the process, and that is where a forgotten `await` in a `try` block leads."
---

## `try` and `catch` around an `await`

When a promise rejects, `await` turns that rejection into a thrown error at the point of the `await`. So the ordinary `try` and `catch` that you already know catch async failures, with no special syntax:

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

`loadConfig` throws, which rejects its promise. `await loadConfig()` throws that error again inside `main`, and the `catch` handles it. The `console.log("loaded", ...)` in the `try` block never runs. To a function that awaits, a thrown error and a rejected promise are the same thing. The cast `(err as Error)` is a shortcut for this first example, and the next section replaces it with a check.

## The catch variable is `unknown`

Under `strict`, the variable in a `catch` is typed `unknown`, because anything can be thrown, such as an `Error`, a string or any other value. Reading `.message` from it directly is an error:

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

`TS18046` says that `err` is `unknown`, and the position `(9,17)` points at the `err` in `err.message`. You must prove what it is before using it. The usual proof is `instanceof Error`, which narrows `err` to `Error` inside the branch, where `.message` is safe:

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

This compiles without errors and prints `failed: disk full`. The `unknown` catch variable and throws of values that are not `Error` objects are covered in depth in [[errors-and-result-types]]. Here the point is only that async errors reach `catch` as ordinary throws, and you narrow them the ordinary way.

```quiz
id: eh-await-throws
question: "A `try` block runs `await loadData()`, and the promise from `loadData` rejects. What happens?"
options:
  - text: "The rejection is thrown at the `await`, and the `catch` block handles it"
    correct: true
  - "Nothing, because a rejected promise cannot be caught with `try` and `catch`"
  - "The program crashes at once, because a rejection ends the process before the `catch` runs"
  - "The `catch` block runs, and `await` also returns `undefined` to the `try` block"
explain: "`await` on a rejected promise throws the rejection reason into the surrounding function, so a `try` and `catch` around the `await` catch it like a synchronous throw. Without the `await`, the rejection would escape the `try` entirely."
```

## The forgotten await

The most common async bug is leaving out `await`. The call still runs, but you get the promise, not the value it will produce:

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

`forgotten` is `Promise { 3 }`, a promise object printed as one, while `awaited` is the number `3`. If you then use `forgotten` as if it were a number, the results are wrong in ways that are hard to trace. `"count: " + forgotten` gives `count: [object Promise]`, and a condition such as `if (forgotten)` is always true, because every promise is truthy. The compiler catches some of these uses. It reports `TS2365` for `forgotten + 1` and `TS2801` for `if (forgotten)`, but string concatenation compiles without an error.

The compiler also helps when the result flows into a place with a known type, because a `Promise<number>` where a `number` is expected is a type error:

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

`TS2322` catches it, and the position `(6,9)` points at `n`. The annotation says that `n` is a `number`, but `fetchCount()` without `await` is a `Promise<number>`. Add the `await` and the types match. But the compiler catches this only when there is a type to clash with. Assign the result to a `const` with an inferred type, or pass it where a `Promise` or `any` is accepted, and the missing `await` gets through to runtime.

The worse side of the bug is in a `try` block. A promise that is not awaited does not throw into the surrounding `try`, so its rejection escapes entirely:

```text
async function main() {
  try {
    fail()              // no await, so the rejection is NOT caught here
  } catch (err) {
    console.log("caught:", err)   // never runs
  }
}
```

Because nothing awaited `fail()`, the `catch` never sees its rejection. Instead the runtime reports an unhandled promise rejection, and Node ends the process. The fix is the word the code is missing, `await fail()`, which sends the rejection into the `try`. The compiler does not warn about a promise used as a statement like this, so you have to look for it yourself or use a linter rule.

```quiz
id: eh-forgot-await
question: "`const n = fetchCount()` is written without `await`, where `fetchCount` returns `Promise<number>`. What is `n`?"
options:
  - text: "A `Promise<number>`, the promise object itself, not the number"
    correct: true
  - "The number that the promise resolves to, because the call runs at once"
  - "`undefined` until the promise settles, because the value is not ready yet"
  - "A compile error in every case, because a promise must always be awaited"
explain: "Without `await`, `n` is the promise itself, and in a string it prints `[object Promise]`. The compiler catches this only when `n` meets a place that expects a `number`, such as a `number` annotation or arithmetic. In a `const` with an inferred type that is used loosely, the mistake reaches runtime."
```

```mistakes
- **Forgetting `await` before a call whose result you use.** You get the `Promise`, not the value, so a string shows `[object Promise]` and a condition is always true. The compiler flags arithmetic and conditions on a promise, but not string concatenation. Add the `await`.
- **Expecting `try` and `catch` to catch a rejection that is not awaited.** The rejection escapes the `try` and becomes an unhandled rejection. Only a promise that is awaited, or that has a `.catch()`, is caught.
- **Reading `.message` from the catch variable directly.** It is `unknown` under `strict`. Narrow it with `if (err instanceof Error)` first.
- **Returning without awaiting inside a `try`.** `return doWork()` with no `await` in a `try` lets a rejection escape the block, because the function has already returned the promise. Write `return await doWork()` when you need the `catch` to see the failure.
```

## Practice

```task
id: eh-catch-async
title: Catch an async failure
goal: |
  Work in `~/lab/async-await-and-concurrency/errors`. Write `fetch.ts` with three parts:

  - An async function `fetchName(): Promise<string>` that throws `new Error("network down")`.
  - An async function `main` that awaits `fetchName()` inside a `try` block, narrows the caught value with `instanceof Error` and prints `error:` followed by the message.
  - A call to `main()`.

  A second check looks for `instanceof Error` in `fetch.ts`. The output of `node fetch.ts` must be exactly:

  ```
  error: network down
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/errors
hints:
  - 'Throw inside the async function, so that its promise rejects.'
  - 'Wrap `await fetchName()` in `try` and `catch`.'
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
  Work in `~/lab/async-await-and-concurrency/errors`. Write `count.ts` with three parts:

  - An async function `getCount(): Promise<number>` that returns `10`.
  - An async function `main` that assigns `getCount()` to `const total: number` without `await` and then prints `total + 1`.
  - A call to `main()`.

  The check runs `tsc --noEmit count.ts`, and its output must contain `TS2322`, which shows that the missing `await` is a type error here.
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
