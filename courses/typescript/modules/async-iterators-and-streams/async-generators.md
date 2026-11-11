---
id: async-generators
title: "Async generators"
summary: "An `async function*` is to an async iterable what a plain `function*` is to a sync one: the easiest way to produce a sequence, written as straight-line code with `yield`, except now you may `await` between yields. This lesson writes an async generator that paces its output with real delays, reads the `AsyncGenerator<Y, R, N>` type the compiler infers, chains generators into a transform pipeline, and watches an annotated yield type catch a wrong value with `TS2322`."
minutes: 26
objectives:
  - "Produce an asynchronous sequence with `async function*` and `yield`"
  - "`await` between yields to pace a sequence over time"
  - "Read the inferred `AsyncGenerator<Y, R, N>` type, including a literal-union yield"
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
    note: "The operator at the heart of every generator. In an async generator it still pauses and produces one value, but the surrounding code may `await` between yields."
  - title: "MDN: AsyncIterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncIterator
    kind: docs
    note: "The object an async generator returns. Reading its shape explains why a generator object is both an async iterator and async-iterable at once."
---

## A generator that can wait

Writing `[Symbol.asyncIterator]` and a promise-returning `next()` by hand, as the last lesson did, is the long way round. The short way is an **async generator**: a function declared `async function*`. Inside it you `yield` values as in any generator, and because the function is `async` you may `await` between them. Calling it returns an async generator object that is both an async iterator and async-iterable, so `for await...of` consumes it directly.

Here a `heartbeat` yields three beats, pausing ten milliseconds before each. Watch the output interleave with the surrounding log:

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

`main` prints `start`, then the loop pulls the generator: it runs up to the first `await delay(10)`, waits, yields `beat 1`, and suspends. Each loop turn resumes it to the next `yield`. After the third beat the `while` ends, the generator finishes, and `done` prints. The `await` inside the generator is the whole point — the sequence is produced *over time*, and the consumer's loop waits for each value exactly as if it were reading from a slow source.

## The type the compiler infers

Leave the yield type off and the compiler works it out, just as for a sync generator — and just as precisely. Emit a declaration and read it:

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

The inferred type is `AsyncGenerator<1 | 2, void, unknown>`. Read the three parameters: `Y` (what it yields) is `1 | 2`, a union of the literal types that actually leave the generator — not widened to `number`. `R` (its return type) is `void`, because the body never `return`s a value. `N` (the type `next(x)` accepts) is `unknown`, because the body never reads a `yield` result. These are the same `Y, R, N` positions as a sync `Generator`, with `Async` on the front.

```quiz
id: ag-infer
question: "An unannotated `async function*` yields `1` then `2`. What does the compiler infer as its type?"
options:
  - text: "`AsyncGenerator<1 | 2, void, unknown>`"
    correct: true
  - "`AsyncGenerator<number, void, unknown>`"
  - "`Promise<number[]>`"
  - "`AsyncIterable<any>`"
explain: "The yield type is inferred as a union of the literal types actually yielded — `1 | 2`, not the wide `number`. Return type is `void` (no `return` value), and the `next()` channel is `unknown` (no `yield` result is read). It widens to `number` only if the yielded expressions are themselves typed `number`."
```

## Chaining generators into a pipeline

Because an async generator both consumes (`for await`) and produces (`yield`), one can wrap another — a filter or a map that is itself an async iterable. Stack them and you have a streaming pipeline where each stage pulls from the one before, one value at a time:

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

`source` yields `1, 2, 3, 4`. `evens` pulls each and re-yields only `2` and `4`. `times10` pulls those and yields `20` and `40`. Nothing is buffered into an array in between — each stage holds one value at a time and asks the previous stage for the next only when its own consumer asks. That is the shape every stream library is built from: small transforms composed by iteration, not by collecting whole lists.

## A typed yield catches a wrong value

Annotate the yield type and the compiler checks every `yield` against it, the same assignability rule that guards variables and returns:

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

`TS2322` points at `yield "two"`: the declared yield type is `number`, a string is not assignable to it, so the mistake is caught at compile time rather than flowing out to a consumer that expected numbers. Leave the annotation off and the compiler would instead widen the yield type to `string | number`; annotating is how you pin the channel to exactly what you mean.

```quiz
id: ag-yield-error
question: "In `async function* nums(): AsyncGenerator<number>`, the line `yield \"two\"` gives which error?"
options:
  - text: "`TS2322` — `string` is not assignable to `number`"
    correct: true
  - "`TS2504`"
  - "`TS2345`"
  - "No error; `yield` accepts any value"
explain: "The annotated yield type `number` makes the compiler check every `yield`. A yielded string is `TS2322`, the same assignability error seen for variables and returns — now guarding the generator's yield channel."
```

```mistakes
- **Forgetting the `*` and writing a plain `async function`.** `async function f()` returns a single `Promise`; `async function* f()` returns an async iterable you `for await`. The star is what makes it a generator.
- **Spreading an async generator with `[...gen()]`.** Spread uses the *synchronous* iterator, which an async generator does not have — `TS2488`. Collect an async iterable with a `for await` loop that pushes, or an `Array.fromAsync` where available.
- **Expecting `await` to batch values.** `await` inside a generator pauses this one producer; it does not gather the sequence. Each `yield` still emits exactly one value.
- **Blocking the loop with a synchronous wait.** A busy `while` loop between yields freezes the event loop and nothing else runs. Pace a generator with `await delay(...)`, never a spin loop.
```

## Practice

```task
id: ag-countdown
title: Write a paced async generator
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `countdown.ts` with an async generator `function* countdown(from: number): AsyncGenerator<number>` that yields `from, from-1, ... , 1`, pausing a few milliseconds (use a `delay` helper built on `setTimeout`) before each yield. Consume it with `for await...of` from `3` and print each number, then print `liftoff`:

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
  - 'A `delay` helper: `const delay = (ms: number) => new Promise<void>((r) => setTimeout(r, ms))`.'
  - '`await delay(5)` before each `yield`, counting down with a `while` or `for`.'
checks:
  - name: It counts down then prints liftoff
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
  Still in `~/lab/async-iterators-and-streams`, write `pipeline.ts` with an async generator `source()` that yields `"a"`, `"b"`, `"c"`, and a second async generator `shout(input: AsyncIterable<string>)` that pulls each value from `input` with `for await` and yields it uppercased. Drive `shout(source())` with a `for await` loop and print each result:

  ```
  A
  B
  C
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Both functions are `async function*`.'
  - '`shout` takes an `AsyncIterable<string>` and loops it with `for await (const s of input)`.'
  - 'Yield `s.toUpperCase()` from `shout`.'
checks:
  - name: The pipeline uppercases each value
    run: cd /home/learner/lab/async-iterators-and-streams && node pipeline.ts
    expect: |
      A
      B
      C
  - name: shout consumes an async iterable and re-yields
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
