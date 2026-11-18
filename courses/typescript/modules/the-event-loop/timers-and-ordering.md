---
id: timers-and-ordering
title: "Timers and ordering"
summary: "With the task queue and the microtask queue both known, you can predict the exact output of code that mixes `setTimeout` and promises, a common interview question. This lesson works through one mixed example from start to end: all synchronous code first, then the whole microtask queue, then one task at a time. It then shows that `async` and `await` use the same microtask queue with different syntax, so the line after an `await` runs as a microtask, like a `.then` callback."
minutes: 25
objectives:
  - "Order a mix of synchronous code, promises and timers by the two-queue rule"
  - "Apply the sequence of all synchronous code, then every microtask, then one task at a time"
  - "Recognize that code after an `await` resumes as a microtask"
  - "Predict the output of a program that mixes timers and promises"
sources:
  - title: "MDN: JavaScript Execution Model (Job Queue and Event Loop)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#job_queue_and_event_loop
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
  - title: "Node.js Learn: The Node.js Event Loop"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
resources:
  - title: "MDN: Using Promises (Task Queues vs. Microtasks)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises#task_queues_vs._microtasks
    kind: docs
    note: "A worked example in which promise callbacks run before a `setTimeout` callback because they sit on the microtask queue. It matches the first example in this lesson."
  - title: "MDN: async function"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/async_function
    kind: reference
    note: "The reference for async functions, which explains that the body runs synchronously up to the first `await` and that the code after each `await` behaves like a `.then` callback."
---

## One rule for the whole order

Everything from the last two lessons fits into one procedure that the runtime repeats for as long as there is work:

1. Run all the synchronous code currently on the stack until the stack is empty.
2. Run every callback on the microtask queue, such as promise callbacks and the code after an `await`, including any microtasks that those callbacks add.
3. Take one task, such as a timer or an I/O callback, off the task queue, run it to completion and go back to step 2.

So the order is always synchronous code first, then all microtasks, then one task, then all microtasks again, then the next task, and so on. With that sequence you can read any mix of the two. Here is one with two timers and a promise chain of two steps:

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

Trace it with the procedure. In the synchronous pass, `A` and `F` print, the two `setTimeout` calls register `B` and `E` as timers, and the promise chain queues `C` as a microtask. In the microtask pass, `C` runs. When it returns, the promise from its `.then` resolves and queues `D`, which runs in the same pass because the pass empties the queue. In the task pass, `B` runs first because it was registered first, and then `E` runs. Every step follows from the same rule of synchronous code, then all microtasks, then one task at a time.

```quiz
id: to-sequence
question: "In what order does the runtime process work?"
options:
  - text: "All synchronous code, then the whole microtask queue until it is empty, then one task, and then the cycle repeats from the microtasks, because microtasks always run between tasks"
    correct: true
  - "One synchronous statement, one microtask and one task in turn, because the runtime shares time fairly between the queues"
  - "All tasks first and then all microtasks, because timers were scheduled before the promises settled"
  - "Whichever queue is longer goes first, because the runtime clears the bigger backlog first"
explain: "Synchronous code runs until the stack is empty. Then the microtask queue is emptied completely, and then exactly one task runs, after which the microtasks are emptied again."
```

## `await` resumes in a microtask

`async` and `await` do not use a different scheduler. They are promises with different syntax, so they use the same microtask queue. An async function runs synchronously up to its first `await`. The `await` hands control back to the caller, and the code after the `await` is queued as a microtask once the awaited promise settles:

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

`run()` is called synchronously, so `1` and then `2` print, because everything up to the `await` is ordinary synchronous code. At the `await`, `run` pauses and control returns to the top level, which prints `3`. The line that prints `4`, after the `await`, was queued as a microtask, so it runs once the synchronous code is done and the microtask queue is processed. Code after an `await` runs in a later microtask, like a `.then` callback. [[async-await-and-concurrency]] covers `await` itself, and the point here is only that it follows the same ordering.

```quiz
id: to-await
question: "In the run above, why does `3: sync end` print before `4: inside run, after await`?"
options:
  - text: "At the `await`, `run` pauses and returns control to the caller, and the code after the `await` is a microtask, so the remaining synchronous line of the caller runs first"
    correct: true
  - "`await` pauses the whole program for a moment, because it waits for every pending promise"
  - "`run` executes on a background thread, because it is marked `async`"
  - "`console.log` sorts its output by the number at the start, because the lines begin with digits"
explain: "An async function runs synchronously up to the first `await` and then gives control back. The code after the `await` is queued as a microtask, so the synchronous code of the caller, which prints `3`, runs before the resumed line, which prints `4`."
```

```mistakes
- **Guessing instead of applying the procedure.** Synchronous code until the stack is empty, then all microtasks, then one task. Walk any mix through those three steps and the order follows.
- **Thinking `await` blocks the thread.** It pauses only its own async function and returns control to the caller. The thread keeps running other work, and the code after the `await` runs later as a microtask.
- **Expecting the line after `await` to run immediately when the promise is already resolved.** Even `await Promise.resolve()` moves the rest of the function to a microtask, so it never runs inline.
- **Forgetting that a whole `.then` chain runs before any timer.** The callbacks in a chain are microtasks, so they all finish before the next task, however many there are.
```

## Practice

```task
id: to-predict
title: Predict the interleaving
goal: |
  Work in `~/lab/the-event-loop/ordering`. Write `predict.ts` with four statements, in this order:

  - A `console.log` that prints `start`.
  - `setTimeout(() => console.log("timeout"), 0)`.
  - `Promise.resolve().then(() => console.log("promise"))`.
  - A `console.log` that prints `end`.

  Following the sequence of synchronous code, then microtasks, then tasks, the output of `node predict.ts` must be exactly:

  ```
  start
  end
  promise
  timeout
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/ordering
hints:
  - 'Keep the order in the file: `start`, the `setTimeout`, the `.then` and `end`.'
  - 'Both synchronous lines print first.'
  - 'The promise microtask runs before the timer task.'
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
  Work in `~/lab/the-event-loop/ordering`. Write `asyncorder.ts` with two parts:

  - An `async function work()` that prints `before`, then runs `await Promise.resolve()` and then prints `after`.
  - Three top-level statements: `console.log("call")`, a call to `work()` and `console.log("done")`.

  Because the line after the `await` resumes as a microtask, the output of `node asyncorder.ts` must be exactly:

  ```
  call
  before
  done
  after
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/ordering
hints:
  - 'Inside `work`, write `console.log("before")`, then `await Promise.resolve()` and then `console.log("after")`.'
  - 'Print `"call"`, call `work()` and then print `"done"`.'
  - 'Everything up to the `await` is synchronous, and `"after"` waits for a microtask.'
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
