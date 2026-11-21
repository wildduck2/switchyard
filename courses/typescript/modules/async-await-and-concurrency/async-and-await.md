---
id: async-and-await
title: "async and await"
summary: "An `async` function always returns a promise, and `await` inside one pauses until a promise settles and gives you its value. So a tangle of `.then()` callbacks becomes code that reads from top to bottom like ordinary synchronous steps. This lesson writes an async function, reads the `Promise<T>` that the compiler infers for its return, uses `await` to unwrap a result, watches a plain value pass straight through and rewrites a promise chain as a flat sequence of awaited steps."
minutes: 24
objectives:
  - "Write an `async` function and call it"
  - "Read the `Promise<T>` return type that the compiler infers for an async function"
  - "Unwrap a promise with `await`, and know that a value that is not a promise passes through unchanged"
  - "Rewrite a `.then()` chain as a flat sequence of `await` steps"
  - "Explain that `await` is allowed only inside an async function or at the top level of a module"
sources:
  - title: "MDN: async function"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/async_function
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "MDN: Using Promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
    kind: docs
    note: "The guide to the promise model that `async` and `await` are built on. Its examples show the `.then()` chains that this lesson turns into flat code."
  - title: "TypeScript Handbook: Everyday Types (Functions Which Return Promises)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#functions-which-return-promises
    kind: reference
    note: "The handbook example of an `async` function with the return type `Promise<number>`. A promise type is the only return type that an async function may declare."
---

## An async function returns a promise

Put the keyword `async` in front of a function and two things change. Inside it you may use `await`, and whatever it returns is wrapped in a promise. Even when the body returns a plain string, the function returns a `Promise` of that string:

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

The program prints `hello, Ada`. `greet` returns a string, but because it is `async`, callers get a promise, and `main` uses `await` to wait for that promise and take the string out. Ask the compiler what `greet` returns and it confirms the wrapping:

```console runnable
$ tsc --declaration --emitDeclarationOnly greet.ts

$ cat greet.d.ts
declare function greet(name: string): Promise<string>;
declare function main(): Promise<void>;
```

`greet` is typed `(name: string) => Promise<string>`, not `(name: string) => string`. The `async` keyword did that. A returned `T` becomes `Promise<T>`, and a function with no return value, such as `main`, becomes `Promise<void>`. You do not have to write `Promise<...>` on the return yourself, because the compiler infers it from the body and the `async` keyword. Every caller sees from the type that the function is asynchronous.

## `await` unwraps a promise and passes a plain value through

`await` is the other half. It pauses the async function until the promise to its right settles, and then evaluates to the settled value. If you `await` something that is not a promise, it passes through unchanged, so `await` is safe to write even when you are not certain that the value is a promise:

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

`await doubled(21)` waits for the `Promise<number>` and gives `42`. `await 7` has no promise to wait for, so it gives `7`. The type is unwrapped too, so `await doubled(21)` has the type `number`, not `Promise<number>`, and you can use the result as an ordinary number.

```quiz
id: aa-return-type
question: "A function is declared `async function load() { return 42 }`. What is its return type?"
options:
  - text: "`Promise<number>`, because `async` wraps the returned value in a promise"
    correct: true
  - "`number`, because the body returns `42`"
  - "`Promise<void>`, because async functions do not return values"
  - "`Promise<any>`, because the compiler cannot know when the value arrives"
explain: "An `async` function always returns a promise. A body that returns `T` gives the function the type `() => Promise<T>`, so `load` is `() => Promise<number>`. You read the value back out with `await`."
```

## From a chain to a straight line

Before `async` and `await`, you consumed a promise with `.then()`, and each later step went into another callback. Here is a chain with two steps:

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

That works, but every step is a callback, and real code grows harder to follow as the chain gets longer. Written with `await`, the same work is a straight sequence of statements, each using the result of the one before:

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

The output is the same, but `user` and `name` are plain local variables that you can reuse, log or branch on. That is the appeal of `async` and `await`. Asynchronous code reads like synchronous code, with the waiting marked by `await` and nothing else changed. The promise model underneath stays the same, because `await` is a shorter way to write `.then()`, which [[promises]] covers. But your code no longer looks like a pyramid of callbacks.

One rule limits where you may write it. `await` is allowed only inside an `async` function. Use it at the top level of a file with no `import` or `export` and the compiler reports `TS1375`. The one exception is the top level of a module, which has its own conditions and its own lesson at the end of this module.

```quiz
id: aa-await-nonpromise
question: "What does `await 7` evaluate to inside an async function?"
options:
  - text: "`7`, because awaiting a value that is not a promise passes it through unchanged"
    correct: true
  - "A `Promise<number>` that wraps `7`, because `await` always produces a promise"
  - "A syntax error, because you can only `await` a promise"
  - "`undefined`, because there is nothing to wait for"
explain: "`await` on a value that is not a promise gives that value unchanged, one microtask later. That is why `await` is safe on a value that may or may not be a promise. Awaiting a real promise waits for it to settle and gives the settled value."
```

```mistakes
- **Thinking an async function returns the plain value.** It returns a `Promise<T>`. A caller must `await` it or use `.then()`, and reading the result directly gives a pending promise, not the value.
- **Writing `await` outside an async function.** In a file with no `import` or `export`, the compiler reports `TS1375` at the top level. Put the `await` inside an `async` function, or use top-level await in a module, which the top-level-await lesson covers.
- **Annotating the return as `T` instead of `Promise<T>`.** If you write `async function f(): number`, the compiler reports `TS1064`, because the return type of an async function must be a promise. Let it infer the type, or annotate `Promise<number>`.
- **Forgetting that `await` pauses only the current async function.** It does not block the whole program, and other work keeps running while this function waits. The sequential-vs-concurrent lesson covers that.
```

## Practice

```task
id: aa-first-async
title: Write and await an async function
goal: |
  Work in `~/lab/async-await-and-concurrency/intro`. Write `price.ts` with three parts:

  - An `async` function `priceOf(item: string)` that returns the number `1999` for any item.
  - An `async` function `main` that awaits `priceOf("book")` and prints the result.
  - A call to `main()`.

  A second check looks for `async function priceOf` and `await priceOf` in `price.ts`. The output of `node price.ts` must be exactly:

  ```
  1999
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/intro
hints:
  - 'Mark the function `async`, so that callers get a promise.'
  - 'Inside `main`, write `const p = await priceOf("book")`.'
  - 'Call `main()` at the end, so that the code runs.'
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
  Work in `~/lab/async-await-and-concurrency/intro`. Write `ready.ts` with one function, `async function ready()`, that returns the boolean `true` and has no return type annotation.

  The check emits a declaration file with `tsc --declaration --emitDeclarationOnly ready.ts` and looks for `Promise<boolean>` in `ready.d.ts`.
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/intro
hints:
  - 'Leave the return type off and let the compiler infer it.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly ready.ts`.'
  - 'Read `ready.d.ts`, which should show `Promise<boolean>`.'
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
