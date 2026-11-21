---
id: for-await-of
title: "Consuming with for await...of"
summary: "`for await...of` is the loop that drives an async iterable. It calls `[Symbol.asyncIterator]()`, awaits each `next()`, binds the settled value and stops at `done`. It supports `break`, `return` and `throw`, and it calls the `return()` method of the iterator to clean up when the loop leaves early. This lesson breaks out of a loop and watches the sequence stop, and it feeds the loop an array of promises to see the fallback to the synchronous iterator, including the crash that a late rejection causes. It ends with the `TS1103` error that the compiler gives for `for await` outside an async function."
minutes: 25
objectives:
  - "Drive any async iterable with `for await...of`"
  - "Leave a loop early with `break` and see the producer stop"
  - "Use the fallback to the synchronous iterator to await an array of promises, and know when it crashes"
  - "Read the `TS1103` error that `for await` gives outside an async function"
  - "Know that leaving early calls the `return()` method of the iterator for cleanup"
sources:
  - title: "MDN: for await...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for-await...of
  - title: "MDN: Iteration Protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
resources:
  - title: "MDN: break"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/break
    kind: reference
    note: "The statement that leaves a loop early. In a `for await` loop it makes the loop call the `return()` method of the async iterator, so the producer can release what it holds open."
  - title: "MDN: AsyncGenerator.prototype.return()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncGenerator/return
    kind: docs
    note: "The method that `for await...of` calls on an async generator when the loop exits before the sequence ends. It finishes the generator and runs its `finally` blocks."
---

## One loop, awaited each turn

The last two lessons produced async iterables. This one is about `for await...of`, the loop that consumes them. At the start it calls `[Symbol.asyncIterator]()` once. Then on each turn it awaits the promise that `next()` returns, binds `value` to the loop variable and stops when a result has `done: true`. The `await` is what sets it apart from a plain `for...of`. The loop pauses between values, so the body runs only once the next value has settled.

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

The generator could yield four values, but the loop stops asking after `"second"`, so `"third"` and `"fourth"` are never produced. A sequence that the consumer pulls from runs only as far as the consumer pulls. The `break` also does more than jump out. It calls the `return()` method of the iterator, which finishes the generator, so any `finally` block inside the generator runs before the loop ends. That is how a stream backed by a file handle or a socket gets to close it when you stop reading early.

```quiz
id: fa-break
question: "A `for await...of` loop over an async generator that could yield four values breaks after the second. How many values does the generator produce?"
options:
  - text: "Two, because the generator runs only as far as the consumer pulls, and `break` stops the pulling"
    correct: true
  - "Four, because a generator always runs to completion once it starts"
  - "Three, because one extra value is always produced ahead of the loop"
  - "Zero, because `break` discards everything the loop read"
explain: "`for await...of` pulls one value per turn, and `break` stops pulling, so the generator never resumes past its last `yield`. The loop also calls the `return()` method of the iterator, which runs any `finally` in the generator. The two values already printed stay printed."
```

## The synchronous fallback

`for await...of` prefers `[Symbol.asyncIterator]`. If a value does not have it, the loop falls back to the synchronous `[Symbol.iterator]` and awaits each value that it yields. So an array of promises works in the loop. The array has only the synchronous iterator, so the loop reads each promise through it and awaits it in turn:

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

`[slow(1), slow(2), slow(3)]` is an array of three `Promise<number>` values. The loop takes each one with the ordinary iterator of the array, awaits it and binds the resolved `number`, so `v` is `10`, then `20` and then `30`, not three pending promises. All three calls to `slow` start when the array is built, so the work runs at the same time, and the loop only reads the results in order.

This pattern has one risk. If a later promise rejects while the loop is still waiting for an earlier one, nothing handles that rejection yet:

```console runnable
$ cat > late-reject.ts <<'EOF'
function after(ms: number, value: string): Promise<string> {
  return new Promise((resolve) => setTimeout(() => resolve(value), ms))
}

function failAfter(ms: number): Promise<string> {
  return new Promise((_, reject) => setTimeout(() => reject(new Error("second failed")), ms))
}

async function main() {
  try {
    for await (const v of [after(50, "first"), failAfter(10)]) {
      console.log(v)
    }
  } catch (e) {
    console.log("caught:", (e as Error).message)
  }
}

main()
EOF

$ node late-reject.ts
file:///home/learner/lab/async-iterators-and-streams/late-reject.ts:6
  return new Promise((_, reject) => setTimeout(() => reject(new Error("second failed")), ms))
                                                            ^

Error: second failed
    at Timeout._onTimeout (file:///home/learner/lab/async-iterators-and-streams/late-reject.ts:6:61)
    at listOnTimeout (node:internal/timers:685:17)
    at process.processTimers (node:internal/timers:618:7)

Node.js v24.22.2

$ echo "exit $?"
exit 1
```

The second promise rejects after 10 ms, while the loop is still waiting 50 ms for the first one. The loop has not reached the second promise yet, so no handler is attached to it, and Node treats the rejection as unhandled. Node prints the error and ends the process with exit status `1`. The program never prints `first`, and the `catch` never runs. The first line and the caret point at line 6, column 61, the `new Error` that created the error, and the stack below it shows the timer callback that called `reject`. `Promise.all` attaches a handler to every promise at once and passes the first rejection to your `catch`, so use it for a fixed list of promises that can fail. [[async-await-and-concurrency]] covers `Promise.all`.

## Only inside an async function

`for await` pauses with `await`, so it is allowed only where `await` is, which is inside an `async` function or at the top level of a module. Put it in an ordinary function and the compiler stops you before the code runs:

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

The position `(2,7)` points at the `await` in `for await`. `TS1103` says that `for await` needs an `async` function or the top level of a module. The fix is to mark the enclosing function as `async`, as in `async function notAsync()`, which also makes it return a `Promise`. The error is about where the loop is written, not about the value it loops over.

```quiz
id: fa-ts1103
question: "Which error does `for await (const x of items)` give inside a plain function that is not `async`?"
options:
  - text: "`TS1103`, because `for await` is allowed only within async functions and at the top level of modules"
    correct: true
  - "`TS2504`, because `items` needs a `[Symbol.asyncIterator]` method"
  - "`TS2322`, because the loop variable has the wrong type"
  - "No error, because `for await` works in any function"
explain: "`TS1103` is about where the loop is. `for await` pauses with `await`, so it needs an async function or the top level of a module. `TS2504` is a different check, about a value that is not async-iterable. Mark the function `async` to fix `TS1103`."
```

```mistakes
- **Using `Promise.all` when you mean a stream.** `Promise.all` waits for a fixed set of promises and resolves to an array. `for await...of` consumes a sequence of unknown length one value at a time, and you can stop early.
- **Using `for await` over an array of promises that can reject.** A later rejection that arrives while the loop waits on an earlier promise is unhandled, and Node ends the process. Use `Promise.all` for a fixed list of promises that can fail.
- **Writing `for await` in a function that is not `async`.** The compiler reports `TS1103`. Mark the enclosing function `async`, or move the loop to the top level of a module.
- **Assuming `break` leaks the producer.** It does not. `for await` calls the `return()` method of the iterator when it leaves early, so the `finally` of a generator or the close of a stream runs.
- **Expecting `for await` over an array of plain values to await anything.** Only promises are awaited. `for await (const n of [1, 2, 3])` binds `1`, `2` and `3`, and the `await` has nothing to wait for.
```

## Practice

```task
id: fa-take-two
title: Read exactly two values then stop
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `firsttwo.ts` with two parts:

  - An async generator `stream()` that yields `"a"`, `"b"`, `"c"` and `"d"`.
  - An `async function` that loops over `stream()` with `for await...of`, prints each value, uses `break` after printing two and then prints `done` after the loop.

  A second check looks for `break` in `firsttwo.ts`. The output of `node firsttwo.ts` must be exactly:

  ```
  a
  b
  done
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Count the values you have printed in a `let seen = 0`.'
  - 'Call `break` once `seen === 2`.'
  - 'Print `done` after the loop, not inside it.'
checks:
  - name: It prints two values and then done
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
  Work in `~/lab/async-iterators-and-streams`. Write `inorder.ts` with two parts:

  - An `async function double(n: number): Promise<number>` that returns `n * 2`.
  - An `async function` that loops over `[double(1), double(2), double(3)]` with `for await...of` and prints each resolved number.

  The fallback to the synchronous iterator awaits each promise for you. A second check looks for `for await` in `inorder.ts`. The output of `node inorder.ts` must be exactly:

  ```
  2
  4
  6
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'The array holds three `Promise<number>` values, and `for await` awaits each one as it reads it.'
  - 'You do not need `Promise.all` here, because the loop awaits each value through the synchronous iterator of the array, and none of these promises reject.'
  - 'Print `v` directly, because it is a resolved `number`, not a promise.'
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
