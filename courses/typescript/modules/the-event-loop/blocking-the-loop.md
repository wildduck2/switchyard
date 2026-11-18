---
id: blocking-the-loop
title: "Blocking the loop"
summary: "Because there is one thread and one stack, any long synchronous work freezes the whole runtime. No timer fires, no promise callback runs, no I/O result is handled and a browser page stops responding until that work returns. This lesson makes a zero-delay timer wait behind a busy loop and shows that a promise callback waits in the same way, because the stack never clears. The fix is to never hold this thread for long, by splitting the work into chunks, deferring it or moving it to another thread."
minutes: 25
objectives:
  - "Explain why long synchronous work blocks timers, promises and I/O alike"
  - "Watch a queued callback wait behind a busy synchronous loop"
  - "Recognize the signs of a blocked loop, such as a frozen page and late callbacks"
  - "Name the fixes, which are splitting the work into chunks, deferring it and moving it to another thread"
sources:
  - title: "Node.js Learn: Don't Block the Event Loop (or the Worker Pool)"
    url: https://nodejs.org/en/learn/asynchronous-work/dont-block-the-event-loop
  - title: "MDN: JavaScript Execution Model (Never Blocking)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#never_blocking
  - title: "MDN: Web Workers API"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Web_Workers_API
resources:
  - title: "Node.js: Worker Threads"
    url: https://nodejs.org/api/worker_threads.html
    kind: reference
    note: "The Node module that runs JavaScript on other threads, so CPU-heavy work cannot block the main loop. It is the Node version of a browser Web Worker and the offloading fix at the end of this lesson."
  - title: "web.dev: Optimize Long Tasks"
    url: https://web.dev/articles/optimize-long-tasks
    kind: docs
    note: "Ways to split a long job into pieces that yield to the event loop, such as `setTimeout` and `scheduler.yield()`, so input and rendering are not held up. It expands the chunking fix in this lesson."
---

## One thread means one thing blocks everything

One thread brings real benefits, such as no data races and callbacks that never interrupt each other. It also brings one big risk. The thread can do exactly one thing at a time, so while your code is in the middle of a long synchronous computation, nothing else can happen. Timers that are due cannot fire. Promises that have resolved cannot run their callbacks. I/O that has finished cannot report back. In a browser, the page cannot even repaint or respond to a click. Everything waits behind the work that holds the stack.

Watch a zero-delay timer, which you might expect to run as soon as possible, wait behind a loop that keeps the thread busy for about 50 milliseconds:

```console runnable
$ mkdir -p ~/lab/the-event-loop/blocking

$ cd ~/lab/the-event-loop/blocking

$ cat > block.ts <<'EOF'
console.log("1: start")
setTimeout(() => console.log("2: timer set for 0 ms"), 0)
const begin = Date.now()
while (Date.now() - begin < 50) {
  // busy-wait, holding the one thread for ~50 ms
}
console.log("3: finished blocking")
console.log("4: end of script")
EOF

$ node block.ts
1: start
3: finished blocking
4: end of script
2: timer set for 0 ms
```

The timer was scheduled for `0` milliseconds, but its callback printed last, after the busy loop and all the synchronous code. A task can run only between tasks, when the stack is empty, and the `while` loop does not let the stack empty until it finishes. For those 50 milliseconds the runtime is frozen, and that is what a blocked loop means.

```quiz
id: bl-why
question: "Why does the `0 ms` timer callback run only after the busy `while` loop finishes?"
options:
  - text: "The loop holds the single thread, so the stack stays busy, and a queued task can run only between tasks, once the stack is clear"
    correct: true
  - "The real delay of the timer was longer than 50 ms, because Node rounds small delays up to a whole tick"
  - "`setTimeout` callbacks always run after the last line of the file, because Node moves them to the end"
  - "The loop ran on a different thread and finished first, because `while` loops run in the background"
explain: "There is one thread. While the synchronous loop runs, the stack is never empty, so no queued callback can start. The timer waits until the loop returns and the stack clears."
```

## Promises are stuck too

A promise callback has a higher priority than a timer, so it might seem able to get in earlier. But priority decides the order only once the stack is empty. A microtask also runs only when the current code has returned, so synchronous work blocks it exactly like a timer:

```console runnable
$ cat > block-promise.ts <<'EOF'
console.log("1: start")
Promise.resolve().then(() => console.log("2: promise, after the block"))
const begin = Date.now()
while (Date.now() - begin < 50) {
}
console.log("3: blocking loop finished")
EOF

$ node block-promise.ts
1: start
3: blocking loop finished
2: promise, after the block
```

The promise resolved immediately, but its callback still waited for the busy loop, because microtasks, like tasks, run only when the stack is clear. Blocking is not a problem of queue priority. The thread is busy, and no queue can get ahead of a thread that does not give up control. The priority of microtasks over tasks matters only between turns of the loop, and long synchronous work stops those turns from happening.

## The fix is to not hold the thread

You cannot make the thread do two things at once, so the fix is to never hold it for long:

- Chunk it. Split a big loop into slices and schedule each next slice as a task, with `setTimeout` in a browser or `setImmediate` in Node. Between slices, the runtime gets a turn to run other callbacks and, in a browser, to repaint. `queueMicrotask` does not work for this, because microtasks queued during the microtask pass run in that same pass, so the loop never gets its turn.
- Defer it. If the work is not urgent, schedule it as a task so it runs after the current important work instead of in the middle of it. It still blocks while it runs.
- Offload it. Move CPU-heavy work off this thread. A browser Web Worker or a Node worker thread runs it in parallel and posts back a result, so the main loop stays responsive.

One rule is behind all three, which is to keep each turn of the event loop short. A callback that runs for a long time freezes everything else until it returns.

```quiz
id: bl-fix
question: "What is the right fix for a CPU-heavy computation that freezes the UI?"
options:
  - text: "Break it into chunks that yield to the loop, or move it to a Web Worker or worker thread, because either way the main thread is never held for long"
    correct: true
  - "Wrap it in `setTimeout(fn, 0)`, because a timer callback runs without blocking"
  - "Wrap it in `Promise.resolve().then(...)`, because that makes the work asynchronous"
  - "Increase the size limit of the call stack, because a bigger stack can hold more work"
explain: "Blocking comes from long synchronous work holding the one thread. Wrapping it in a timer or promise still runs it synchronously on that thread, only later. The fixes are to chunk it so it yields, or to move it to a worker that runs in parallel."
```

```mistakes
- **Thinking `setTimeout(heavyWork, 0)` unblocks it.** It only delays when `heavyWork` starts. Once it starts, it runs synchronously on the same thread and blocks the loop as before.
- **Expecting a promise callback to run during a synchronous loop.** Microtasks run only when the stack is empty. A busy loop blocks promises and timers alike.
- **Blaming the timer when it fires late.** A `0 ms` timer that fires 50 ms late is not a slow timer but a blocked loop. Look for long synchronous work.
- **Offloading small work.** A worker costs time to start and to pass messages. Keep it for heavy CPU work, and use chunking for lighter work.
```

## Practice

```task
id: bl-observe
title: Watch a timer wait behind a block
goal: |
  Work in `~/lab/the-event-loop/blocking`. Write `freeze.ts` with four parts, in this order:

  - A `console.log` that prints `before`.
  - `setTimeout(() => console.log("timer"), 0)`.
  - A busy-wait `while` loop that uses `Date.now()` to hold the thread for at least 30 milliseconds.
  - A `console.log` that prints `after`.

  The loop blocks the thread, so the timer callback runs only once the loop finishes, and the output of `node freeze.ts` must be exactly:

  ```
  before
  after
  timer
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/blocking
hints:
  - 'Store `const begin = Date.now()` and loop with `while (Date.now() - begin < 30) {}`.'
  - 'Schedule the timer before the loop, and print `"after"` right after the loop.'
  - 'The timer callback is a task, so it waits until the synchronous loop returns.'
checks:
  - name: The timer callback runs after the blocking loop
    run: cd /home/learner/lab/the-event-loop/blocking && node freeze.ts
    expect: |
      before
      after
      timer
solution: |
  cd ~/lab/the-event-loop/blocking
  cat > freeze.ts <<'EOF'
  console.log("before")
  setTimeout(() => console.log("timer"), 0)
  const begin = Date.now()
  while (Date.now() - begin < 30) {
  }
  console.log("after")
  EOF
  node freeze.ts
```

```task
id: bl-promise-blocked
title: A blocked promise waits too
goal: |
  Work in `~/lab/the-event-loop/blocking`. Write `stuck.ts` with four parts, in this order:

  - A `console.log` that prints `open`.
  - `Promise.resolve().then(() => console.log("resolved"))`.
  - A busy-wait `while` loop that holds the thread for at least 30 milliseconds.
  - A `console.log` that prints `closed`.

  The promise microtask cannot run until the stack clears, so the output of `node stuck.ts` must be exactly:

  ```
  open
  closed
  resolved
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/blocking
hints:
  - 'Attach the `.then` before the loop, with a callback that prints `"resolved"`.'
  - 'Use the same `Date.now()` busy-wait loop for at least 30 ms.'
  - 'Microtasks run only when the stack is empty, so `"resolved"` is last.'
checks:
  - name: The promise microtask also waits behind the block
    run: cd /home/learner/lab/the-event-loop/blocking && node stuck.ts
    expect: |
      open
      closed
      resolved
solution: |
  cd ~/lab/the-event-loop/blocking
  cat > stuck.ts <<'EOF'
  console.log("open")
  Promise.resolve().then(() => console.log("resolved"))
  const begin = Date.now()
  while (Date.now() - begin < 30) {
  }
  console.log("closed")
  EOF
  node stuck.ts
```
