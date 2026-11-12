---
id: blocking-the-loop
title: "Blocking the loop"
summary: "Because there is one thread and one stack, any long-running synchronous work freezes the entire runtime: no timer fires, no promise resolves, no I/O completes, and in a browser the page stops responding — all of it waits for that work to return. This lesson makes a zero-delay timer wait behind a busy loop, shows that a promise microtask is stuck just the same because the stack never clears, and names the real fix: never do long synchronous work on this thread — chunk it, defer it, or move it off-thread."
minutes: 25
objectives:
  - "Explain why long synchronous work blocks timers, promises and I/O alike"
  - "Observe a queued callback wait behind a busy synchronous loop"
  - "Recognise the symptoms of a blocked loop (frozen UI, delayed callbacks)"
  - "State the fixes: break work into chunks, defer it, or offload it"
sources:
  - title: "Node.js: Don't block the event loop"
    url: https://nodejs.org/en/learn/asynchronous-work/dont-block-the-event-loop
  - title: "MDN: The event loop — never blocking"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#never_blocking
  - title: "MDN: Web Workers API"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Web_Workers_API
resources:
  - title: "Node.js: Worker threads"
    url: https://nodejs.org/api/worker_threads.html
    kind: reference
    note: "Node's way to move CPU-heavy work off the main thread so it cannot block the loop — the server-side counterpart to a browser Web Worker. The offloading fix named at the end of this lesson."
  - title: "MDN: Optimizing long tasks"
    url: https://developer.mozilla.org/en-US/docs/Web/Performance/Guides/Long_tasks
    kind: docs
    note: "Practical techniques for breaking a long synchronous job into chunks that yield to the event loop, so callbacks and rendering are not starved. Expands the 'chunk it' fix."
---

## One thread means one thing blocks everything

The runtime's strength — one thread, no data races, callbacks that never interrupt each other — is also its one sharp edge. The thread can do exactly one thing at a time, so if your code is *in the middle of* a long synchronous computation, nothing else can happen. Timers that are due cannot fire. Promises that have resolved cannot run their callbacks. I/O that has finished cannot report back. In a browser, the page cannot even repaint or respond to a click. Everything is queued behind the work that holds the stack.

Watch a zero-delay timer, which "should" run as soon as possible, wait behind a loop that busies the thread for about 50 milliseconds:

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

The timer was scheduled for `0` milliseconds, but its callback printed **last** — after the busy loop and all the synchronous code. A task can only run between tasks, when the stack is empty, and the `while` loop never lets the stack empty until it finishes. For those 50 milliseconds the runtime is frozen: that is a blocked loop.

```quiz
id: bl-why
question: "Why does the `0 ms` timer callback run only after the busy `while` loop finishes?"
options:
  - text: "The loop holds the single thread, so the stack never empties; a queued task can only run between tasks, once the stack is clear"
    correct: true
  - "The timer's real delay was longer than 50 ms by coincidence"
  - "`setTimeout` callbacks always run at the end of the file"
  - "The loop ran on a different thread and finished first"
explain: "There is one thread. While the synchronous loop runs, the stack is never empty, so no queued callback can start. The timer waits until the loop returns and the stack clears."
```

## Promises are stuck too

It is tempting to think a promise, being higher priority, could slip in — but priority only decides the order *once the stack is empty*. A promise microtask also runs only between the thread's turns, so it is blocked by synchronous work exactly like a timer:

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

The promise resolved immediately, but its callback still waited for the busy loop, because microtasks — like macrotasks — run only when the stack is clear. Blocking is not a queue-priority problem; it is a *the-thread-is-busy* problem, and no queue can jump a thread that never yields. The lesson: the microtask/macrotask priority you learned matters only between turns, and long synchronous work is what stops the turns from happening.

## The fix: don't hold the thread

You cannot make the thread do two things at once, so the fix is to never hold it for long:

- **Chunk it.** Split a big loop into slices and `setTimeout`/`queueMicrotask` the next slice, so the loop yields between slices and the runtime can service other callbacks and (in a browser) repaint.
- **Defer it.** If the work is not urgent, schedule it as a task so it runs after the current important work, not in the middle of it.
- **Offload it.** Move genuinely CPU-heavy work off this thread entirely — a browser **Web Worker** or a Node **worker thread** runs it in parallel and posts back a result, leaving the main loop responsive.

The one rule behind all three: keep each turn of the event loop short. A callback that runs for a long time is a callback that freezes everything else until it returns.

```quiz
id: bl-fix
question: "What is the right fix for a CPU-heavy computation that freezes the UI?"
options:
  - text: "Break it into chunks that yield to the loop, or move it to a Web Worker / worker thread off the main thread"
    correct: true
  - "Wrap it in `setTimeout(fn, 0)` so it runs instantly without blocking"
  - "Wrap it in `Promise.resolve().then(...)` to make it asynchronous"
  - "Increase the call-stack size limit"
explain: "Blocking is caused by long synchronous work holding the one thread. Wrapping it in a timer or promise still runs it synchronously on that thread. The fixes are to chunk it so it yields, or to offload it to a worker that runs in parallel."
```

```mistakes
- **Thinking `setTimeout(heavyWork, 0)` unblocks it.** It only delays when `heavyWork` starts; once it starts, it runs synchronously on the same thread and blocks just as hard.
- **Expecting a promise to run during a synchronous loop.** Microtasks run only when the stack is empty. A busy loop blocks promises and timers alike.
- **Measuring responsiveness by the timer delay.** A `0 ms` timer that fires 50 ms late is not a slow timer — it is a blocked loop. Look for long synchronous work.
- **Offloading trivial work.** A worker has setup and messaging cost. Reserve it for genuinely heavy CPU work; for light work, chunking is enough.
```

## Practice

```task
id: bl-observe
title: Watch a timer wait behind a block
goal: |
  Work in `~/lab/the-event-loop/blocking`. Write `freeze.ts` that: prints `"before"`; schedules `setTimeout(() => console.log("timer"), 0)`; then runs a busy-wait `while` loop using `Date.now()` that holds the thread for at least 30 milliseconds; then prints `"after"`.

  Because the loop blocks the thread, the timer callback runs only once it finishes, so the output must be:

  ```
  before
  after
  timer
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/blocking
hints:
  - 'Capture `const begin = Date.now()` and loop `while (Date.now() - begin < 30) {}`.'
  - 'Schedule the timer before the loop; print `"after"` right after the loop.'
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
  Still in `~/lab/the-event-loop/blocking`, write `stuck.ts` that: prints `"open"`; attaches `Promise.resolve().then(() => console.log("resolved"))`; runs a busy-wait `while` loop holding the thread for at least 30 milliseconds; then prints `"closed"`.

  Because the promise microtask cannot run until the stack clears, the output must be:

  ```
  open
  closed
  resolved
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/blocking
hints:
  - 'Attach the `.then` before the loop; it prints `"resolved"`.'
  - 'Use the same `Date.now()` busy-wait pattern for 30+ ms.'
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
