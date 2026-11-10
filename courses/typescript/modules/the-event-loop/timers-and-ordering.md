---
id: timers-and-ordering
title: "Timers and ordering"
summary: "With the task queue and the microtask queue both in hand, you can predict the exact output of code that mixes `setTimeout` and promises — the classic interview question. This lesson works one interleaved example end to end: all synchronous code first, then the whole microtask queue, then one macrotask at a time, and shows that `async`/`await` is the same microtask machinery wearing different syntax, so the line after an `await` is a microtask just like a `.then` callback."
minutes: 25
objectives:
  - "Order a mix of synchronous code, promises and timers by the two-queue rule"
  - "Apply the sequence: all sync, then drain microtasks, then each macrotask"
  - "Recognise that code after an `await` resumes as a microtask"
  - "Predict the output of an interleaved timer-and-promise program"
sources:
  - title: "MDN: Event loop"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#event_loop
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
  - title: "Node.js: The event loop, timers, and process.nextTick"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
resources:
  - title: "MDN: Using promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
    kind: docs
    note: "How `then` chaining and async functions schedule their continuations, the behavior that fixes the ordering in this lesson. Read alongside the worked example."
  - title: "MDN: async function"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/async_function
    kind: reference
    note: "The precise rule that an async function runs synchronously up to its first `await`, then schedules the rest as a microtask. The reference for this lesson's `await` section."
---

## One rule for the whole order

Everything from the last two lessons collapses into a single procedure the runtime repeats forever:

1. Run all the **synchronous** code currently on the stack, to the bottom.
2. The stack is empty: **drain the entire microtask queue** (promises, `await` continuations), including any microtasks those add.
3. Take **one task** (macrotask) off the task queue — a timer, an I/O callback — run it to completion, then go back to step 2.

So the order is always: sync first, then all microtasks, then one macrotask, then all microtasks again, then the next macrotask, and so on. Hold that sequence and you can read any interleaving. Here is one with two timers and a two-step promise chain:

```console runnable
$ mkdir -p ~/lab/the-event-loop/ordering

$ cd ~/lab/the-event-loop/ordering

$ cat > mix.ts <<'EOF'
console.log("A: sync start")
setTimeout(() => console.log("B: timeout one"), 0)
Promise.resolve()
  .then(() => console.log("C: promise one"))
  .then(() => console.log("D: promise two"))
setTimeout(() => console.log("E: timeout two"), 0)
console.log("F: sync end")
EOF

$ node mix.ts
A: sync start
F: sync end
C: promise one
D: promise two
B: timeout one
E: timeout two
```

Trace it with the procedure. **Sync** pass: `A` and `F` print; the two `setTimeout` calls enqueue `B` and `E` as macrotasks; the promise chain enqueues `C` as a microtask. **Microtask** drain: `C` runs and its `.then` enqueues `D`, which — because draining goes to empty — also runs, printing `D`. **Macrotask** pass: `B` runs (first registered), then `E`. Every step follows from "sync, then all microtasks, then one macrotask at a time."

```quiz
id: to-sequence
question: "What is the order the runtime processes work in, each turn of the loop?"
options:
  - text: "All synchronous code, then the whole microtask queue (to empty), then one macrotask — repeating"
    correct: true
  - "One synchronous statement, one microtask, one macrotask, round-robin"
  - "All macrotasks first, then all microtasks"
  - "Whichever queue is longer goes first"
explain: "Synchronous code runs to the bottom of the stack; then the microtask queue is drained completely; then exactly one macrotask runs, after which microtasks drain again. Sync, micro (all), one macro, repeat."
```

## await is a microtask in disguise

`async`/`await` is not a different scheduler — it is promises with nicer syntax, so it rides the **same** microtask queue. An async function runs synchronously up to its first `await`; the `await` hands control back to the caller, and the code *after* the `await` is scheduled as a microtask to resume when the awaited promise settles:

```console runnable
$ cat > await.ts <<'EOF'
async function run() {
  console.log("2: inside run, before await")
  await Promise.resolve()
  console.log("4: inside run, after await")
}
console.log("1: sync start")
run()
console.log("3: sync end")
EOF

$ node await.ts
1: sync start
2: inside run, before await
3: sync end
4: inside run, after await
```

`run()` is called synchronously, so `1` then `2` print in order — everything up to the `await` is ordinary synchronous code. At the `await`, `run` suspends and control returns to the top level, which prints `3`. The line after the `await` (`4`) was queued as a microtask, so it runs once the synchronous code is done and the microtask queue drains. "After an `await`" means "in a later microtask," exactly like a `.then` callback. The module on async and await builds on this; here the point is only that it obeys the same ordering.

```quiz
id: to-await
question: "In the run above, why does `3: sync end` print before `4: inside run, after await`?"
options:
  - text: "At the `await`, `run` suspends and returns control to the caller; the code after the `await` is a microtask, so the caller's remaining synchronous line runs first"
    correct: true
  - "`await` pauses the whole program for a moment, then resumes everything"
  - "`run` executes on a background thread"
  - "`console.log` numbers its own output"
explain: "An async function runs synchronously up to the first `await`, then yields. The continuation after `await` is scheduled as a microtask, so the caller's synchronous code (`3`) runs before the resumed line (`4`)."
```

```mistakes
- **Guessing instead of applying the procedure.** Sync to the bottom, then all microtasks, then one macrotask. Walk any interleaving through those three steps and the order falls out.
- **Thinking `await` blocks the thread.** It suspends only its own async function and returns control to the caller. The thread keeps running other work; the continuation is a microtask.
- **Expecting the line after `await` to run immediately when the promise is already resolved.** Even `await Promise.resolve()` defers the rest to a microtask — never inline.
- **Forgetting that a `.then` chain all drains before any timer.** Chained continuations are microtasks; they finish before the next macrotask regardless of how many there are.
```

## Practice

```task
id: to-predict
title: Predict the interleaving
goal: |
  Work in `~/lab/the-event-loop/ordering`. Write `predict.ts` that, in this source order: prints `"start"` synchronously; schedules `setTimeout(() => console.log("timeout"), 0)`; attaches `Promise.resolve().then(() => console.log("promise"))`; prints `"end"` synchronously.

  Applying the sequence (sync, then microtasks, then macrotasks), the output must be:

  ```
  start
  end
  promise
  timeout
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/ordering
hints:
  - 'Keep the source order: `start`, the `setTimeout`, the `.then`, `end`.'
  - 'Both synchronous lines print first.'
  - 'The promise microtask drains before the timer macrotask.'
checks:
  - name: The mixed program prints in the predicted order
    run: cd /home/learner/lab/the-event-loop/ordering && node predict.ts
    expect: |
      start
      end
      promise
      timeout
solution: |
  cd ~/lab/the-event-loop/ordering
  cat > predict.ts <<'EOF'
  console.log("start")
  setTimeout(() => console.log("timeout"), 0)
  Promise.resolve().then(() => console.log("promise"))
  console.log("end")
  EOF
  node predict.ts
```

```task
id: to-await-order
title: Order an async function
goal: |
  Still in `~/lab/the-event-loop/ordering`, write `asyncorder.ts` with an `async function work()` that prints `"before"`, then `await`s `Promise.resolve()`, then prints `"after"`. Call `work()` between a synchronous `console.log("call")` before it and `console.log("done")` after it.

  Because the line after `await` resumes as a microtask, the output must be:

  ```
  call
  before
  done
  after
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/ordering
hints:
  - 'Inside `work`: `console.log("before")`, then `await Promise.resolve()`, then `console.log("after")`.'
  - 'Print `"call"`, then call `work()`, then print `"done"`.'
  - 'Everything up to the `await` is synchronous; `"after"` is deferred to a microtask.'
checks:
  - name: The async function interleaves with the caller as predicted
    run: cd /home/learner/lab/the-event-loop/ordering && node asyncorder.ts
    expect: |
      call
      before
      done
      after
solution: |
  cd ~/lab/the-event-loop/ordering
  cat > asyncorder.ts <<'EOF'
  async function work() {
    console.log("before")
    await Promise.resolve()
    console.log("after")
  }
  console.log("call")
  work()
  console.log("done")
  EOF
  node asyncorder.ts
```
