---
id: the-async-iterable-protocol
title: "The async iterable protocol"
summary: "Where a synchronous iterable carries `[Symbol.iterator]`, an *asynchronous* iterable carries `[Symbol.asyncIterator]` — one method that returns an async iterator whose `next()` hands back a `Promise` of `{ value, done }` instead of the plain object. This lesson writes that method by hand, drives it with `for await...of`, confirms that async generators and web `ReadableStream`s already carry it while an array and a number do not, and reads the one error a missing method gives: `TS2504` at compile time."
minutes: 26
objectives:
  - "State the one method a value needs to be async-iterable"
  - "Write an async iterator whose `next()` returns a `Promise<IteratorResult<T>>`"
  - "Drive an async iterable with `for await...of`"
  - "Recognise that async generators and `ReadableStream` are async-iterable but an array is not"
  - "Read the `TS2504` error a missing `[Symbol.asyncIterator]` gives"
sources:
  - title: "MDN: Symbol.asyncIterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/asyncIterator
  - title: "MDN: Iteration protocols — the async iterator and async iterable protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols#the_async_iterator_and_async_iterable_protocols
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
resources:
  - title: "MDN: for await...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for-await...of
    kind: reference
    note: "The loop that consumes any async iterable. It is the async counterpart of `for...of`, and the whole reason the `[Symbol.asyncIterator]` method exists."
  - title: "TypeScript lib: AsyncIterator and AsyncIterable"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html#asynchronous-iterators
    kind: docs
    note: "Where asynchronous iterators were added to the language and the lib types, with the `AsyncIterator<T>` / `AsyncIterable<T>` shapes this lesson implements."
---

## A sequence that arrives over time

A synchronous iterable (the module [[iterators-and-generators]]) answers one question: *give me the next value, now.* But some sequences cannot answer *now* — lines read from a file, rows streamed from a database, messages arriving on a socket. Each next value is a `Promise`, settled whenever the data turns up. That is what an **async iterable** is for.

The contract mirrors the synchronous one exactly, shifted by one `Promise`. A value is async-iterable if it has a method keyed by the built-in symbol `Symbol.asyncIterator`. That method returns an **async iterator** — an object with a `next()` that returns a `Promise<IteratorResult<T>>` rather than a bare `IteratorResult<T>`. The consumer awaits each `next()`, reads `value`, and stops at `done: true`, just as before.

## Writing one by hand

Here is a `Ticker` that counts up to a maximum. The method that matters is `[Symbol.asyncIterator]()`; its `next()` returns an already-resolved promise each step, so you can see the shape without any real delay yet:

```console runnable
$ mkdir -p ~/lab/async-iterators-and-streams

$ cd ~/lab/async-iterators-and-streams

$ cat > ticker.ts <<'EOF'
class Ticker {
  private max: number
  constructor(max: number) {
    this.max = max
  }
  [Symbol.asyncIterator](): AsyncIterator<number> {
    let n = 0
    const max = this.max
    return {
      next(): Promise<IteratorResult<number>> {
        if (n < max) {
          n = n + 1
          return Promise.resolve({ value: n, done: false })
        }
        return Promise.resolve({ value: undefined, done: true })
      },
    }
  }
}

async function main() {
  const ticker = new Ticker(3)
  for await (const n of ticker) {
    console.log(n)
  }
}

main()
EOF

$ node ticker.ts
1
2
3
```

`for await (const n of ticker)` called `ticker[Symbol.asyncIterator]()`, then awaited each `next()` in turn — printing `1`, `2`, `3`, and stopping when `next()` resolved to `{ done: true }`. Two details carry the whole protocol: the method's return type is `AsyncIterator<number>`, and each `next()` returns a `Promise<IteratorResult<number>>`. Drop the `Promise` and you are back to a synchronous iterator; wrap it and you have the asynchronous one.

Note the class uses an explicit `this.max = max` assignment rather than a `constructor(private max: number)` parameter property — that keeps the file runnable under a bare `node ticker.ts`, which strips types but cannot synthesize a parameter property's hidden field.

```quiz
id: aip-which-method
question: "What makes a value usable in a `for await...of` loop?"
options:
  - text: "A `[Symbol.asyncIterator]()` method that returns an async iterator whose `next()` returns a `Promise<IteratorResult<T>>`"
    correct: true
  - "A `[Symbol.iterator]()` method that returns a synchronous iterator"
  - "A `.then()` method, so the value is a promise"
  - "A `.next()` method that returns a bare `{ value, done }` object"
explain: "Async iterability is one method keyed by `Symbol.asyncIterator`, returning an async iterator. Its `next()` returns a *promise* of the result, which `for await...of` awaits each step. (A sync `[Symbol.iterator]` also works in `for await`, as a fallback — but the async method is the protocol this lesson is about.)"
```

## What carries the method

TypeScript's lib declares `AsyncIterable<T>` as exactly "has `[Symbol.asyncIterator]` returning an `AsyncIterator<T>`," and a few built-ins satisfy it. Ask at runtime which values carry the method:

```console runnable
$ cat > builtins.ts <<'EOF'
async function* gen() {
  yield 1
}

console.log(typeof (gen() as any)[Symbol.asyncIterator])
console.log(typeof ([1, 2] as any)[Symbol.asyncIterator])
console.log(typeof ([1, 2] as any)[Symbol.iterator])
console.log(typeof (ReadableStream.prototype as any)[Symbol.asyncIterator])
EOF

$ node builtins.ts
function
undefined
function
function
```

An async generator object (`gen()`) carries `[Symbol.asyncIterator]` — that is the next lesson. A plain array does **not**: its second line is `undefined`. But an array *does* carry the synchronous `[Symbol.iterator]` (third line, `function`), which is why `for await` can still consume it as a fallback. And a web `ReadableStream` carries `[Symbol.asyncIterator]` (fourth line) — streaming data is async-iterable, the subject of a later lesson. The `as any` on each line only silences the type checker so you can ask the raw runtime question.

## The error a missing method gives

Point `for await...of` at a value that is neither async-iterable nor iterable — a number — and the compiler refuses:

```console runnable
$ cat > err-noniter.ts <<'EOF'
async function run() {
  const n = 42
  for await (const v of n) {
    console.log(v)
  }
}
run()
EOF

$ tsc --noEmit err-noniter.ts
err-noniter.ts(3,25): error TS2504: Type '42' must have a '[Symbol.asyncIterator]()' method that returns an async iterator.
```

`TS2504` is the async twin of the `TS2488` you met for `for...of`. It names the exact missing method: to appear after `for await ... of`, the value must have `[Symbol.asyncIterator]` (or, as a fallback, `[Symbol.iterator]`). A number has neither, so the loop is rejected before it runs.

```quiz
id: aip-ts2504
question: "`for await (const v of 42)` fails to compile with which error?"
options:
  - text: "`TS2504` — the type must have a `[Symbol.asyncIterator]()` method that returns an async iterator"
    correct: true
  - "`TS2488` — the type must have a `[Symbol.iterator]()` method"
  - "`TS2322` — type mismatch"
  - "No error; any value can follow `for await`"
explain: "`TS2504` is the async-iteration counterpart of `TS2488`. It says the value needs `[Symbol.asyncIterator]` (or a sync `[Symbol.iterator]` fallback). A number has neither. `TS2488` is the error the *synchronous* `for...of` gives."
```

```mistakes
- **Returning a bare `{ value, done }` from an async iterator's `next()`.** An async iterator's `next()` must return a `Promise<IteratorResult<T>>`. Returning the plain object makes it a *synchronous* iterator — valid, but not the async protocol.
- **Confusing a promise with an async iterable.** A `Promise<T[]>` resolves to a whole array at once; an `AsyncIterable<T>` yields values one at a time, each awaited. `await` a promise; `for await` an async iterable.
- **Expecting an array to carry `[Symbol.asyncIterator]`.** It does not — only the synchronous `[Symbol.iterator]`. `for await` consumes an array through that sync fallback, not an async method.
- **Writing `[Symbol.asyncIterator]` as a string key.** The key is the symbol, in computed-property brackets `[Symbol.asyncIterator]()`. A method named `"Symbol.asyncIterator"` does nothing.
```

## Practice

```task
id: aip-make-async-iterable
title: Make a class async-iterable
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `pager.ts` with a class `Pager` that stores a private `pages: string[]` set in its constructor (use an explicit `this.pages = pages` assignment), and is async-iterable by giving it a `[Symbol.asyncIterator]()` method that returns an async iterator. The iterator's `next()` returns a `Promise<IteratorResult<string>>` — resolved with `{ value, done: false }` while pages remain, then `{ value: undefined, done: true }`.

  Construct a `Pager` over `["p1", "p2"]`, consume it with `for await...of`, and print each page on its own line:

  ```
  p1
  p2
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'The method key is the computed `[Symbol.asyncIterator]()`, not a string.'
  - 'Each `next()` returns `Promise.resolve({ value, done })`; track the index in a closure variable.'
  - 'Consume it inside an `async function` with `for await (const page of pager)`.'
checks:
  - name: It async-iterates the pages in order
    run: cd /home/learner/lab/async-iterators-and-streams && node pager.ts
    expect: |
      p1
      p2
  - name: It implements the Symbol.asyncIterator method
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE '\[Symbol.asyncIterator\]' pager.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > pager.ts <<'EOF'
  class Pager {
    private pages: string[]
    constructor(pages: string[]) {
      this.pages = pages
    }
    [Symbol.asyncIterator](): AsyncIterator<string> {
      let i = 0
      const pages = this.pages
      return {
        next(): Promise<IteratorResult<string>> {
          if (i < pages.length) {
            const value = pages[i]
            i = i + 1
            return Promise.resolve({ value, done: false })
          }
          return Promise.resolve({ value: undefined, done: true })
        },
      }
    }
  }

  async function main() {
    const pager = new Pager(["p1", "p2"])
    for await (const page of pager) {
      console.log(page)
    }
  }

  main()
  EOF
  node pager.ts
```

```task
id: aip-ts2504-fix
title: Read and fix a TS2504
goal: |
  Still in `~/lab/async-iterators-and-streams`, write `broken.ts` that tries to `for await...of` over the number `7` inside an `async function`, and confirm the compiler rejects it with `TS2504`.

  Run `tsc --noEmit broken.ts` and capture the error. The check greps the compiler output for the error code.
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Put the loop in an `async function`, then call it.'
  - '`for await (const v of 7)` is the line that fails.'
  - 'The error names the missing `[Symbol.asyncIterator]` method.'
checks:
  - name: The compiler reports TS2504
    run: cd /home/learner/lab/async-iterators-and-streams && tsc --noEmit broken.ts 2>&1 | grep -q 'TS2504' && echo found
    expect: found
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > broken.ts <<'EOF'
  async function run() {
    const value = 7
    for await (const v of value) {
      console.log(v)
    }
  }
  run()
  EOF
  tsc --noEmit broken.ts
```
