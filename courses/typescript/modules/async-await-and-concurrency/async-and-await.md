---
id: async-and-await
title: "async and await"
summary: "An `async` function always returns a promise, and `await` inside one pauses until a promise settles and hands you its value — so a tangle of `.then()` callbacks becomes code that reads top to bottom like ordinary synchronous steps. This lesson writes an async function, reads the `Promise<T>` the compiler infers for its return, uses `await` to unwrap a result (and watches a plain value pass straight through), and rewrites a promise chain as a flat sequence of awaited steps."
minutes: 24
objectives:
  - "Write an `async` function and call it"
  - "Read the `Promise<T>` return type the compiler infers for an async function"
  - "Unwrap a promise with `await`, and know a non-promise passes through unchanged"
  - "Rewrite a `.then()` chain as a flat sequence of `await` steps"
  - "Explain that `await` is only legal inside an async function (or a module top level)"
sources:
  - title: "MDN: async function"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/async_function
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "MDN: Using promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
    kind: docs
    note: "The guide to the promise model that async/await is sugar over — read it to see the `.then()` shape this lesson flattens."
  - title: "TypeScript 2.1 release notes: async/await"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-1.html
    kind: reference
    note: "Where TypeScript's async/await support is described, including how the return type is always a promise."
---

## An async function returns a promise

Put the keyword `async` in front of a function and two things change. Inside it you may use `await`, and whatever it returns is wrapped in a promise. Even when the body returns a plain string, the *function* hands back a `Promise` of that string:

```console runnable
$ mkdir -p ~/lab/async-await-and-concurrency/intro

$ cd ~/lab/async-await-and-concurrency/intro

$ cat > greet.ts <<'EOF'
async function greet(name: string) {
  return `hello, ${name}`
}

async function main() {
  const message = await greet("Ada")
  console.log(message)
}

main()
EOF

$ node greet.ts
hello, Ada
```

The program prints `hello, Ada`. `greet` returns a string literal, but because it is `async`, callers get a promise — and `main` uses `await` to wait for that promise and pull the string out. Ask the compiler what `greet` returns and it confirms the wrapping:

```console runnable
$ tsc --declaration --emitDeclarationOnly greet.ts

$ cat greet.d.ts
declare function greet(name: string): Promise<string>;
declare function main(): Promise<void>;
```

`greet` is typed `(name: string) => Promise<string>`, not `=> string`. The `async` keyword did that: a returned `T` becomes `Promise<T>`, and a function with no return becomes `Promise<void>`. You never write `Promise<...>` on the return yourself — the compiler infers it from the body and the `async` keyword. This is why you cannot forget that an async function is asynchronous: its type says so.

## await unwraps a promise — and lets a plain value through

`await` is the other half. It pauses the async function until the promise to its right settles, then evaluates to the settled value. If you `await` something that is *not* a promise, it passes straight through unchanged, so `await` is always safe to write even when you are not certain the value is a promise:

```console runnable
$ cat > plain.ts <<'EOF'
async function doubled(n: number) {
  return n * 2
}

async function main() {
  // await unwraps a promise...
  console.log(await doubled(21))
  // ...and passes a plain value straight through
  console.log(await 7)
}

main()
EOF

$ node plain.ts
42
7
```

`await doubled(21)` waits for the `Promise<number>` and gives `42`. `await 7` has no promise to wait for, so it is just `7`. The value's *type* is unwrapped too: `await doubled(21)` has type `number`, not `Promise<number>`. That unwrapping is what makes the next value usable as an ordinary number.

```quiz
id: aa-return-type
question: "A function is declared `async function load() { return 42 }`. What is its return type?"
options:
  - text: "`Promise<number>` — `async` wraps the returned value in a promise"
    correct: true
  - "`number` — it returns `42`"
  - "`Promise<void>` — async functions do not return values"
  - "`Promise<any>`"
explain: "An `async` function always returns a promise. A body that returns `T` gives the function the type `() => Promise<T>`, so `load` is `() => Promise<number>`. You read that value back out with `await`."
```

## From a chain to a straight line

Before `async`/`await`, you consumed a promise with `.then()`, and each follow-up step nested in another callback. Here is a two-step chain:

```console runnable
$ cat > thenonly.ts <<'EOF'
function fetchUser(id: number): Promise<{ id: number; name: string }> {
  return Promise.resolve({ id, name: "Ada" })
}

fetchUser(1)
  .then((user) => user.name)
  .then((name) => console.log("name is", name))
EOF

$ node thenonly.ts
name is Ada
```

That works, but every step is a callback, and real code grows sideways as the chain lengthens. Written with `await`, the same work is a straight sequence of statements, each using the result of the one before:

```console runnable
$ cat > flat.ts <<'EOF'
function fetchUser(id: number): Promise<{ id: number; name: string }> {
  return Promise.resolve({ id, name: "Ada" })
}

async function main() {
  const user = await fetchUser(1)
  const name = user.name
  console.log("name is", name)
}

main()
EOF

$ node flat.ts
name is Ada
```

Same output, but `user` and `name` are plain local variables you can reuse, log, or branch on. This is the whole appeal of `async`/`await`: asynchronous code that reads like synchronous code, with the waiting marked by `await` and nothing else changed. The promise model underneath is unchanged — `await` is sugar over `.then()`, covered in [[promises]] — but your code no longer looks like a pyramid of callbacks.

One rule bounds where you may write it: `await` is only legal inside an `async` function. Use it at the top level of a plain script and the compiler rejects it; the one exception is the top level of a module, which has its own conditions and its own lesson at the end of this module.

```quiz
id: aa-await-nonpromise
question: "What does `await 7` evaluate to inside an async function?"
options:
  - text: "`7` — awaiting a non-promise passes the value through unchanged"
    correct: true
  - "A `Promise<number>` wrapping `7`"
  - "It is a syntax error — you can only `await` a promise"
  - "`undefined`"
explain: "`await` on a value that is not a promise yields that value unchanged (after one microtask tick). This is why `await` is safe on a value that may or may not be a promise. Awaiting an actual promise waits for it to settle and yields the settled value."
```

```mistakes
- **Thinking an async function returns the plain value.** It returns a `Promise<T>`. A caller must `await` it (or use `.then()`); reading the result directly gives a pending promise, not the value.
- **Writing `await` outside an async function.** It is a syntax error in a plain script. Put the `await` inside an `async` function, or use top-level await in a module (its own lesson).
- **Annotating the return as `T` instead of `Promise<T>`.** If you write `async function f(): number`, the compiler errors — an async function's return type must be a promise. Let it infer, or annotate `Promise<number>`.
- **Forgetting that `await` pauses only the current async function.** It does not block the whole program; other work keeps running while this function waits. That is the subject of the sequential-versus-concurrent lesson.
```

## Practice

```task
id: aa-first-async
title: Write and await an async function
goal: |
  Work in `~/lab/async-await-and-concurrency/intro`. Write `price.ts` with an `async` function `priceOf(item: string)` that returns the number `1999` for any item, and a `main` that awaits it for `"book"` and prints the result.

  The output must be exactly:

  ```
  1999
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/intro
hints:
  - 'Mark the function `async` so callers get a promise.'
  - 'Inside `main`, write `const p = await priceOf("book")`.'
  - 'Call `main()` at the end so the code runs.'
checks:
  - name: It prints the awaited price
    run: cd /home/learner/lab/async-await-and-concurrency/intro && node price.ts
    expect: "1999"
  - name: It uses async and await
    run: cd /home/learner/lab/async-await-and-concurrency/intro && grep -q 'async function priceOf' price.ts && grep -q 'await priceOf' price.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/intro
  cat > price.ts <<'EOF'
  async function priceOf(item: string) {
    return 1999
  }

  async function main() {
    const p = await priceOf("book")
    console.log(p)
  }

  main()
  EOF
  node price.ts
```

```task
id: aa-infer-promise
title: Confirm the inferred Promise return
goal: |
  Still in `~/lab/async-await-and-concurrency/intro`, write `ready.ts` with a single `async function ready()` that returns the boolean `true`, with NO return annotation. Emit a declaration file and confirm the compiler inferred `Promise<boolean>`.
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/intro
hints:
  - 'Leave the return type off and let the compiler infer it.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly ready.ts`.'
  - 'Read `ready.d.ts`; it should show `Promise<boolean>`.'
checks:
  - name: The declaration shows the inferred Promise return
    run: cd /home/learner/lab/async-await-and-concurrency/intro && tsc --declaration --emitDeclarationOnly ready.ts && grep -q 'Promise<boolean>' ready.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/intro
  cat > ready.ts <<'EOF'
  async function ready() {
    return true
  }
  EOF
  tsc --declaration --emitDeclarationOnly ready.ts
  cat ready.d.ts
```
