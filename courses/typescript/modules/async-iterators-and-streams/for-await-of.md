---
id: for-await-of
title: "Consuming with for await...of"
summary: "`for await...of` is the one loop that drives an async iterable: it calls `[Symbol.asyncIterator]()`, awaits each `next()`, binds the settled value, and stops at `done` — and it still runs `break`, `return` and `throw`, calling the iterator's `return()` to clean up when the loop leaves early. This lesson breaks out of a loop and watches the sequence stop, feeds it a plain array of promises to see the synchronous-iterator fallback resolve each one, and reads the `TS1103` the compiler gives when `for await` appears outside an async function."
minutes: 25
objectives:
  - "Drive any async iterable with `for await...of`"
  - "Leave a loop early with `break` and see the producer stop"
  - "Use the synchronous-iterator fallback to await an array of promises"
  - "Read the `TS1103` error `for await` gives outside an async function"
  - "Know that early exit calls the iterator's `return()` for cleanup"
sources:
  - title: "MDN: for await...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for-await...of
  - title: "MDN: Iteration protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
resources:
  - title: "MDN: break"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/break
    kind: reference
    note: "Leaving a `for await` loop early is what triggers the async iterator's `return()` method, so the producer can release whatever it held open."
  - title: "MDN: AsyncIterator.prototype.return()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncIterator/return
    kind: docs
    note: "The method `for await...of` calls when the loop exits before the sequence is exhausted — the hook every stream and generator uses to clean up."
---

## One loop, awaited each turn

The last two lessons produced async iterables. This one is about the single construct that consumes them: `for await...of`. Each turn it does four things — call `[Symbol.asyncIterator]()` once at the start, `await` the promise `next()` returns, bind `value` to the loop variable, and stop when a result comes back `done: true`. The `await` is the difference from a plain `for...of`: the loop suspends between values, so the body never runs until the next value has actually settled.

Because it is a real loop, `break`, `return` and `throw` all work inside it. Here a loop reads four lines but breaks after the second:

```console runnable
$ cd ~/lab/async-iterators-and-streams

$ cat > consume.ts <<'EOF'
async function* lines(): AsyncGenerator<string> {
  yield "first"
  yield "second"
  yield "third"
  yield "fourth"
}

async function main() {
  let count = 0
  for await (const line of lines()) {
    count = count + 1
    console.log(count, line)
    if (line === "second") {
      break
    }
  }
  console.log("stopped after", count)
}

main()
EOF

$ node consume.ts
1 first
2 second
stopped after 2
```

The generator *could* yield four values, but the loop stops asking after `"second"`. `"third"` and `"fourth"` are never produced — a pull sequence only runs as far as its consumer pulls. The `break` also does more than jump out: it calls the iterator's `return()` method, the generator's cleanup hook, so any `finally` block inside the generator runs before the loop ends. That is how a stream backed by a file handle or socket gets to close it when you stop reading early.

```quiz
id: fa-break
question: "A `for await...of` loop over an async generator that *could* yield four values `break`s after the second. How many values does the generator produce?"
options:
  - text: "Two — a pull sequence only runs as far as the consumer pulls, and `break` stops the pulling"
    correct: true
  - "Four — the generator always runs to completion once started"
  - "Three — one extra value is always buffered ahead"
  - "Zero — `break` discards everything the loop read"
explain: "`for await...of` pulls one value per turn; `break` stops pulling, so the generator is never resumed past the point it last yielded. It also calls the iterator's `return()`, running any `finally` in the generator for cleanup. The two values already logged stand."
```

## The synchronous fallback

`for await...of` prefers `[Symbol.asyncIterator]`, but if a value does not have it, the loop falls back to the synchronous `[Symbol.iterator]` — and then *awaits each value it yields*. That makes one common pattern just work: an array of promises. The array has only the sync iterator, so the loop reads each promise through it and awaits it in turn:

```console runnable
$ cat > sync-fallback.ts <<'EOF'
async function slow(n: number): Promise<number> {
  return n * 10
}

async function main() {
  for await (const v of [slow(1), slow(2), slow(3)]) {
    console.log(v)
  }
}

main()
EOF

$ node sync-fallback.ts
10
20
30
```

`[slow(1), slow(2), slow(3)]` is an array of three `Promise<number>`. The loop takes each with the array's ordinary iterator, awaits it, and binds the resolved `number` — so `v` is `10`, then `20`, then `30`, not three pending promises. This is the everyday way to await a fixed list of promises *in order*, one after another. (To await them *concurrently* and get them all at once you would reach for `Promise.all` instead — the module [[async-await-and-concurrency]] draws that line.)

## Only inside an async function

`for await` suspends on `await`, so it is only legal where `await` is: inside an `async` function, or at the top level of a module. Put it in an ordinary function and the compiler stops you before the code runs:

```console runnable
$ cat > err-sync.ts <<'EOF'
function notAsync() {
  for await (const x of [1, 2]) {
    console.log(x)
  }
}
notAsync()
EOF

$ tsc --noEmit err-sync.ts
err-sync.ts(2,7): error TS1103: 'for await' loops are only allowed within async functions and at the top levels of modules.
```

`TS1103` is specific: `for await` needs an `async` context. The fix is to mark the enclosing function `async` (`async function notAsync()`), which also makes it return a `Promise`. The error is a syntax-level guard — it fires on where the loop is written, not on what it iterates, so you see it even before the iterable's type is checked.

```quiz
id: fa-ts1103
question: "Writing `for await (const x of items)` inside a plain (non-async) `function` gives which error?"
options:
  - text: "`TS1103` — `for await` is only allowed within async functions and at module top level"
    correct: true
  - "`TS2504` — the type needs a `[Symbol.asyncIterator]` method"
  - "`TS2322` — type mismatch"
  - "No error; `for await` works in any function"
explain: "`TS1103` guards the *context*: `for await` suspends on `await`, so it needs an async function or module top level. `TS2504` is about the *value* not being async-iterable — a different check. Mark the function `async` to fix `TS1103`."
```

```mistakes
- **Reaching for `Promise.all` when you mean a stream.** `Promise.all` waits for a *fixed, known* set of promises and resolves to an array. `for await...of` consumes an *open-ended* sequence one value at a time, where you may stop early. They are different tools.
- **Writing `for await` in a non-async function.** It is a `TS1103`, not a runtime surprise. Mark the enclosing function `async`, or move the loop to module top level.
- **Assuming `break` leaks the producer.** It does not — `for await` calls the iterator's `return()` on early exit, so a generator's `finally` (or a stream's close) runs. Leaving a loop early is a supported, clean operation.
- **Expecting `for await` over an array of plain values to await anything.** Only values that are *promises* are awaited. `for await (const n of [1, 2, 3])` just binds `1, 2, 3` — the `await` has nothing to wait on.
```

## Practice

```task
id: fa-take-two
title: Read exactly two values then stop
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `firsttwo.ts` with an async generator `stream()` that yields `"a"`, `"b"`, `"c"`, `"d"`. Consume it with `for await...of`, print each value, and `break` after you have printed two. Then print `done`:

  ```
  a
  b
  done
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Count the values you have printed in a `let seen = 0`.'
  - '`break` once `seen === 2`.'
  - 'Print `done` after the loop, not inside it.'
checks:
  - name: It prints two values then done
    run: cd /home/learner/lab/async-iterators-and-streams && node firsttwo.ts
    expect: |
      a
      b
      done
  - name: It breaks out of the loop
    run: cd /home/learner/lab/async-iterators-and-streams && grep -q 'break' firsttwo.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > firsttwo.ts <<'EOF'
  async function* stream(): AsyncGenerator<string> {
    yield "a"
    yield "b"
    yield "c"
    yield "d"
  }

  async function main() {
    let seen = 0
    for await (const v of stream()) {
      console.log(v)
      seen = seen + 1
      if (seen === 2) {
        break
      }
    }
    console.log("done")
  }

  main()
  EOF
  node firsttwo.ts
```

```task
id: fa-await-list
title: Await a list of promises in order
goal: |
  Still in `~/lab/async-iterators-and-streams`, write `inorder.ts` with an `async function double(n: number): Promise<number>` that returns `n * 2`. Build an array `[double(1), double(2), double(3)]` and drive it with `for await...of`, printing each resolved number. The synchronous-iterator fallback awaits each promise for you:

  ```
  2
  4
  6
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'The array holds three `Promise<number>`; `for await` awaits each as it reads it.'
  - 'You do not need `Promise.all` here — the loop awaits each value through the array''s sync iterator.'
  - 'Print `v` directly; it is a resolved `number`, not a promise.'
checks:
  - name: It prints the doubled values in order
    run: cd /home/learner/lab/async-iterators-and-streams && node inorder.ts
    expect: |
      2
      4
      6
  - name: It uses for await over the array
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'for await' inorder.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > inorder.ts <<'EOF'
  async function double(n: number): Promise<number> {
    return n * 2
  }

  async function main() {
    for await (const v of [double(1), double(2), double(3)]) {
      console.log(v)
    }
  }

  main()
  EOF
  node inorder.ts
```
