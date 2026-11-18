---
id: async-generators
title: "Async generators"
summary: "An `async function*` does for async iterables what a plain `function*` does for synchronous ones. It is the easiest way to produce a sequence, written as straight-line code with `yield`, and it can also `await` between yields. This lesson writes an async generator that paces its output with real delays and reads the `AsyncGenerator<Y, R, N>` type that the compiler infers. It then chains generators into a pipeline of transforms and watches an annotated yield type catch a wrong value with `TS2322`."
minutes: 26
objectives:
  - "Produce an asynchronous sequence with `async function*` and `yield`"
  - "`await` between yields to pace a sequence over time"
  - "Read the inferred `AsyncGenerator<Y, R, N>` type, including a yield type that is a union of literals"
  - "Chain async generators into a transform pipeline"
  - "Annotate a yield type and read the `TS2322` a wrong `yield` raises"
sources:
  - title: "MDN: async function*"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/async_function*
  - title: "MDN: AsyncGenerator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncGenerator
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
resources:
  - title: "MDN: yield"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield
    kind: reference
    note: "The operator that every generator is built on. In an async generator it still pauses and produces one value, and the code around it can `await` between yields."
  - title: "MDN: AsyncIterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncIterator
    kind: docs
    note: "The prototype that every async generator object inherits from. Its `[Symbol.asyncIterator]` method returns the object itself, which is why a generator object is both an async iterator and async-iterable."
---

## A generator that can wait

Writing `[Symbol.asyncIterator]` and a `next()` that returns promises by hand, as the last lesson did, is the long way. The short way is an *async generator*, a function declared with `async function*`. Inside it you `yield` values as in any generator, and because the function is `async` you can `await` between them. Calling it returns an async generator object that is both an async iterator and async-iterable, so `for await...of` consumes it directly.

Here a `heartbeat` yields three beats and pauses 10 ms before each. Watch where its output lands between the other logs:

```console runnable
$ cd ~/lab/async-iterators-and-streams

$ cat > timed.ts <<'EOF'
function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

async function* heartbeat(): AsyncGenerator<string> {
  let beat = 1
  while (beat <= 3) {
    await delay(10)
    yield `beat ${beat}`
    beat = beat + 1
  }
}

async function main() {
  console.log("start")
  for await (const b of heartbeat()) {
    console.log(b)
  }
  console.log("done")
}

main()
EOF

$ node timed.ts
start
beat 1
beat 2
beat 3
done
```

`main` prints `start`, and then the loop pulls values from the generator. The generator runs up to the first `await delay(10)`, waits, yields `beat 1` and pauses. Each turn of the loop resumes it up to the next `yield`. After the third beat the `while` ends, the generator finishes and `done` prints. The `await` inside the generator is what makes it different from a synchronous one. The sequence is produced over time, and the loop of the consumer waits for each value, as if it were reading from a slow source.

## The type the compiler infers

Leave the yield type off and the compiler works it out, as it does for a synchronous generator. Emit a declaration and read it:

```console runnable
$ cat > counts.ts <<'EOF'
export async function* counts() {
  yield 1
  yield 2
}
EOF

$ tsc --declaration --emitDeclarationOnly counts.ts

$ cat counts.d.ts
export declare function counts(): AsyncGenerator<1 | 2, void, unknown>;
```

`tsc` prints nothing and writes `counts.d.ts`, and its one line shows the inferred type `AsyncGenerator<1 | 2, void, unknown>`. It has three parameters:

- `Y`, the type of the values it yields, is `1 | 2`. That is a union of the literal types that leave the generator, not widened to `number`.
- `R`, the return type, is `void`, because the body never returns a value.
- `N`, the type that `next(x)` accepts, is `unknown`, because the body never reads the result of a `yield`.

These are the same `Y`, `R` and `N` positions as in a synchronous `Generator`, with `Async` in front.

```quiz
id: ag-infer
question: "An unannotated `async function*` yields `1` then `2`. What does the compiler infer as its type?"
options:
  - text: "`AsyncGenerator<1 | 2, void, unknown>`, because the yield type is the union of the literals it yields"
    correct: true
  - "`AsyncGenerator<number, void, unknown>`, because yielded numbers are widened to `number`"
  - "`Promise<number[]>`, because an async function returns a promise of all its values"
  - "`AsyncIterable<any>`, because the compiler cannot infer the type of yielded values"
explain: "The yield type is inferred as a union of the literal types that are yielded, `1 | 2`, not the wider `number`. The return type is `void` because there is no `return` value, and the `next()` type is `unknown` because no `yield` result is read. The yield type becomes `number` only if the yielded expressions already have the type `number`."
```

## Chaining generators into a pipeline

An async generator can both consume values with `for await` and produce them with `yield`, so one generator can wrap another. A filter or a map written that way is itself an async iterable. Stack them and you have a streaming pipeline in which each stage pulls from the one before it, one value at a time:

```console runnable
$ cat > compose.ts <<'EOF'
async function* source(): AsyncGenerator<number> {
  yield 1
  yield 2
  yield 3
  yield 4
}

async function* evens(input: AsyncIterable<number>): AsyncGenerator<number> {
  for await (const n of input) {
    if (n % 2 === 0) {
      yield n
    }
  }
}

async function* times10(input: AsyncIterable<number>): AsyncGenerator<number> {
  for await (const n of input) {
    yield n * 10
  }
}

async function main() {
  for await (const v of times10(evens(source()))) {
    console.log(v)
  }
}

main()
EOF

$ node compose.ts
20
40
```

`source` yields `1`, `2`, `3` and `4`. `evens` pulls each one and yields only `2` and `4` again. `times10` pulls those and yields `20` and `40`. Nothing is collected into an array between the stages. Each stage holds one value at a time and asks the stage before it for the next value only when its own consumer asks. Stream libraries are built in the same way, from small transforms joined by iteration instead of by collecting whole lists.

## A typed yield catches a wrong value

Annotate the yield type and the compiler checks every `yield` against it, with the same assignability rule that it applies to variables and return values:

```console runnable
$ cat > badyield.ts <<'EOF'
async function* nums(): AsyncGenerator<number> {
  yield 1
  yield "two"
}

nums()
EOF

$ tsc --noEmit badyield.ts
badyield.ts(3,9): error TS2322: Type 'string' is not assignable to type 'number'.
```

The position `(3,9)` points at the string `"two"` after `yield`. The declared yield type is `number`, and a string is not assignable to it, so the compiler catches the mistake before it reaches a consumer that expects numbers. Without the annotation, the compiler would infer the yield type as `"two" | 1` and accept the string. The annotation states which values the generator may yield, so that the compiler can enforce it.

```quiz
id: ag-yield-error
question: "In `async function* nums(): AsyncGenerator<number>`, the line `yield \"two\"` gives which error?"
options:
  - text: "`TS2322`, because `string` is not assignable to the declared yield type `number`"
    correct: true
  - "`TS2504`, because the generator is not async-iterable"
  - "`TS2345`, because `yield` passes its value as an argument"
  - "No error, because `yield` accepts any value"
explain: "The annotated yield type `number` makes the compiler check every `yield`. A yielded string gives `TS2322`, the same assignability error that variables and return values give."
```

```mistakes
- **Forgetting the `*` and writing a plain `async function`.** `async function f()` returns a single `Promise`, and `async function* f()` returns an async iterable that you loop over with `for await`. The star is what makes it a generator.
- **Spreading an async generator with `[...gen()]`.** Spread uses the synchronous iterator, which an async generator does not have, so the compiler reports `TS2488`. Collect an async iterable with a `for await` loop that pushes into an array. `Array.fromAsync` does the same in Node 24, but with the default settings the compiler reports `TS2550` for it until the `lib` option includes `esnext`.
- **Expecting `await` to batch values.** `await` inside a generator pauses this one producer, and it does not gather the sequence. Each `yield` still produces exactly one value.
- **Blocking the loop with a synchronous wait.** A busy `while` loop between yields freezes the event loop, and nothing else runs. Pace a generator with `await delay(...)`, never with a busy loop.
```

## Practice

```task
id: ag-countdown
title: Write a paced async generator
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `countdown.ts` with three parts:

  - A `delay(ms)` helper that returns a promise resolved by `setTimeout`.
  - An async generator `async function* countdown(from: number): AsyncGenerator<number>` that yields `from`, then `from - 1` and so on down to `1`, and awaits `delay` for a few milliseconds before each `yield`.
  - An `async function` that loops over `countdown(3)` with `for await...of`, prints each number and then prints `liftoff`.

  A second check looks for `async function* countdown` in `countdown.ts`. The output of `node countdown.ts` must be exactly:

  ```
  3
  2
  1
  liftoff
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Declare it `async function* countdown(from: number): AsyncGenerator<number>`.'
  - 'A short `delay` helper is `const delay = (ms: number) => new Promise<void>((r) => setTimeout(r, ms))`.'
  - 'Write `await delay(5)` before each `yield`, and count down with a `while` or a `for` loop.'
checks:
  - name: It counts down and then prints liftoff
    run: cd /home/learner/lab/async-iterators-and-streams && node countdown.ts
    expect: |
      3
      2
      1
      liftoff
  - name: It is an async generator
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'async function\* countdown' countdown.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > countdown.ts <<'EOF'
  function delay(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms))
  }

  async function* countdown(from: number): AsyncGenerator<number> {
    for (let n = from; n >= 1; n = n - 1) {
      await delay(5)
      yield n
    }
  }

  async function main() {
    for await (const n of countdown(3)) {
      console.log(n)
    }
    console.log("liftoff")
  }

  main()
  EOF
  node countdown.ts
```

```task
id: ag-map-stage
title: Chain a mapping generator
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `pipeline.ts` with three parts:

  - An async generator `source()` that yields `"a"`, `"b"` and `"c"`.
  - An async generator `shout(input: AsyncIterable<string>)` that pulls each value from `input` with `for await` and yields it in uppercase.
  - An `async function` that loops over `shout(source())` with `for await` and prints each result.

  A second check looks for `AsyncIterable<string>` in `pipeline.ts`. The output of `node pipeline.ts` must be exactly:

  ```
  A
  B
  C
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Both functions are `async function*`.'
  - '`shout` takes an `AsyncIterable<string>` and loops over it with `for await (const s of input)`.'
  - 'Yield `s.toUpperCase()` from `shout`.'
checks:
  - name: The pipeline uppercases each value
    run: cd /home/learner/lab/async-iterators-and-streams && node pipeline.ts
    expect: |
      A
      B
      C
  - name: shout takes an async iterable
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'AsyncIterable<string>' pipeline.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > pipeline.ts <<'EOF'
  async function* source(): AsyncGenerator<string> {
    yield "a"
    yield "b"
    yield "c"
  }

  async function* shout(input: AsyncIterable<string>): AsyncGenerator<string> {
    for await (const s of input) {
      yield s.toUpperCase()
    }
  }

  async function main() {
    for await (const out of shout(source())) {
      console.log(out)
    }
  }

  main()
  EOF
  node pipeline.ts
```
