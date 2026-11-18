---
id: the-async-iterable-protocol
title: "The async iterable protocol"
summary: "A synchronous iterable has a `[Symbol.iterator]` method, and an asynchronous iterable has a `[Symbol.asyncIterator]` method. That one method returns an async iterator, whose `next()` returns a `Promise` of `{ value, done }` instead of the plain object. This lesson writes that method by hand and drives it with `for await...of`. It confirms that async generators and web `ReadableStream` objects already have the method while an array and a number do not, and it reads `TS2504`, the compile error that a missing method gives."
minutes: 26
objectives:
  - "State the one method a value needs to be async-iterable"
  - "Write an async iterator whose `next()` returns a `Promise<IteratorResult<T>>`"
  - "Drive an async iterable with `for await...of`"
  - "Recognize that async generators and `ReadableStream` are async-iterable but an array is not"
  - "Read the `TS2504` error that a missing `[Symbol.asyncIterator]` gives"
sources:
  - title: "MDN: Symbol.asyncIterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/asyncIterator
  - title: "MDN: Iteration Protocols (The Async Iterator and Async Iterable Protocols)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols#the_async_iterator_and_async_iterable_protocols
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
resources:
  - title: "MDN: for await...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for-await...of
    kind: reference
    note: "The loop that consumes any async iterable. It is the async version of `for...of`, and it is the main caller of the `[Symbol.asyncIterator]` method."
  - title: "TypeScript 2.3 Release Notes (Async Iteration)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html#async-iteration
    kind: docs
    note: "The release that added async iterators, async generators and `for await...of` to TypeScript, with the `AsyncIterator` and `AsyncIterable` types that this lesson implements."
---

## A sequence that arrives over time

A synchronous iterable, which [[iterators-and-generators]] covers, hands over the next value right away. Some sequences cannot do that, such as lines read from a file, rows streamed from a database or messages arriving on a socket. For those, each next value is a `Promise` that settles whenever the data turns up. That is what an *async iterable* is for.

The contract is the same as the synchronous one, with one `Promise` added. A value is async-iterable if it has a method keyed by the built-in symbol `Symbol.asyncIterator`. That method returns an *async iterator*, an object with a `next()` that returns a `Promise<IteratorResult<T>>` instead of a bare `IteratorResult<T>`. The consumer awaits each `next()`, reads `value` and stops at `done: true`, as with a synchronous iterator.

## Writing one by hand

Here is a `Ticker` that counts up to a maximum. The method that matters is `[Symbol.asyncIterator]()`. Its `next()` returns a promise that is already resolved at each step, so you can see the shape without any real delay yet:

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

`for await (const n of ticker)` called `ticker[Symbol.asyncIterator]()` and then awaited each `next()` in turn. It printed `1`, `2` and `3`, and it stopped when `next()` resolved to `{ done: true }`. Two details make up the whole protocol. The method returns an `AsyncIterator<number>`, and each `next()` returns a `Promise<IteratorResult<number>>`. Without the `Promise`, you have the synchronous protocol again.

The class sets `this.max = max` in the constructor instead of using a parameter property such as `constructor(private max: number)`. That keeps the file runnable with `node ticker.ts`. Node removes type annotations, but it does not generate the field that a parameter property declares, so it refuses to run a file that has one.

```quiz
id: aip-which-method
question: "What makes a value usable in a `for await...of` loop?"
options:
  - text: "A `[Symbol.asyncIterator]()` method that returns an async iterator whose `next()` returns a `Promise<IteratorResult<T>>`, because that is the async iterable protocol"
    correct: true
  - "Only a `.then()` method, because a promise can be looped over"
  - "Only a `.next()` method on the value itself, because the loop calls `next()` directly"
  - "Only a `length` property, because the loop counts up to it"
explain: "Async iterability is one method keyed by `Symbol.asyncIterator` that returns an async iterator. Its `next()` returns a promise of the result, which `for await...of` awaits at each step. A synchronous `[Symbol.iterator]` also works in `for await` as a fallback, but this lesson is about the async method."
```

## What carries the method

The TypeScript lib declares `AsyncIterable<T>` as any value with a `[Symbol.asyncIterator]` method that returns an `AsyncIterator<T>`, and a few built-ins match it. Ask at runtime which values have the method:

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

The first line shows that the object returned by `gen()`, an async generator, has `[Symbol.asyncIterator]`, and the async-generators lesson covers those. The second line shows that a plain array does not. The third line shows that an array does have the synchronous `[Symbol.iterator]`, which is why `for await` can still consume an array as a fallback. The fourth line shows that a web `ReadableStream` has `[Symbol.asyncIterator]`, so streaming data is async-iterable too, and the web-streams lesson covers that. The `as any` on each line only silences the type checker, so that you can ask the runtime directly.

## The error a missing method gives

Point `for await...of` at a value that is neither async-iterable nor iterable, such as a number, and the compiler refuses:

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

The position `(3,25)` points at `n` after the `of`. `TS2504` is the async version of the `TS2488` that `for...of` gives, which [[iterators-and-generators]] covers. It names the missing method. A value after `for await ... of` must have `[Symbol.asyncIterator]`, or `[Symbol.iterator]` as a fallback. A number has neither, so the compiler rejects the loop before it runs.

```quiz
id: aip-ts2504
question: "`for await (const v of 42)` fails to compile with which error?"
options:
  - text: "`TS2504`, because the type must have a `[Symbol.asyncIterator]()` method that returns an async iterator"
    correct: true
  - "`TS2488`, because `for await` checks for `[Symbol.iterator]()` like `for...of`"
  - "`TS2322`, because `42` is not assignable to the loop variable"
  - "No error, because any value can follow `for await`"
explain: "`TS2504` is the async version of `TS2488`. It says that the value needs `[Symbol.asyncIterator]`, or a synchronous `[Symbol.iterator]` as a fallback, and a number has neither. `TS2488` is the error that the synchronous `for...of` gives."
```

```mistakes
- **Returning a bare `{ value, done }` from the `next()` of an async iterator.** That `next()` must return a `Promise<IteratorResult<T>>`. With the return type `AsyncIterator<T>`, a bare object fails to compile with `TS2322`. At runtime `for await` awaits whatever `next()` returns, so only the compiler catches it.
- **Confusing a promise with an async iterable.** A `Promise<T[]>` resolves to a whole array at once, and an `AsyncIterable<T>` yields values one at a time, each awaited. Use `await` on a promise and `for await` on an async iterable.
- **Expecting an array to have `[Symbol.asyncIterator]`.** It has only the synchronous `[Symbol.iterator]`. `for await` consumes an array through that fallback, not through an async method.
- **Writing `[Symbol.asyncIterator]` as a string key.** The key is the symbol, in the brackets of a computed property, `[Symbol.asyncIterator]()`. A method named `"Symbol.asyncIterator"` does nothing.
```

## Practice

```task
id: aip-make-async-iterable
title: Make a class async-iterable
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `pager.ts` with two parts:

  - A class `Pager` with a private field `pages: string[]`, set in the constructor with `this.pages = pages`, and a `[Symbol.asyncIterator]()` method that returns an async iterator. Its `next()` returns a `Promise<IteratorResult<string>>` that resolves to `{ value, done: false }` while pages remain, and then to `{ value: undefined, done: true }`.
  - An `async function` that builds a `Pager` over `["p1", "p2"]` and prints each page with `for await...of`.

  A second check looks for `[Symbol.asyncIterator]` in `pager.ts`. The output of `node pager.ts` must be exactly:

  ```
  p1
  p2
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'The method key is the computed `[Symbol.asyncIterator]()`, not a string.'
  - 'Each `next()` returns `Promise.resolve({ value, done })`. Keep the index in a variable that the iterator closes over.'
  - 'Consume it inside an `async function` with `for await (const page of pager)`.'
checks:
  - name: It iterates over the pages in order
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
  Work in `~/lab/async-iterators-and-streams`. Write `broken.ts` with an `async function` that loops with `for await...of` over the number `7`, and a call to that function.

  The check runs `tsc --noEmit broken.ts`, and its output must contain `TS2504`.
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Put the loop in an `async function`, and then call it.'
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
