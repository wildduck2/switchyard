---
id: microtasks-and-promises
title: "Microtasks and promises"
summary: "Promise callbacks do not go on the task queue with timers — they go on a separate, higher-priority microtask queue that the runtime drains completely after every single task and after the initial run of synchronous code, before it will touch another timer. This lesson shows a promise callback beating a zero-delay timer every time, then proves the microtask queue is drained to empty — including microtasks that other microtasks add while it is draining — so a chain of `.then` callbacks all finish before the next macrotask gets a turn."
minutes: 25
objectives:
  - "Distinguish the microtask queue from the task (macrotask) queue"
  - "Explain why a resolved promise's callback runs before a `setTimeout(…, 0)`"
  - "State that the microtask queue is fully drained between tasks"
  - "Predict that microtasks queued during draining still run before the next task"
sources:
  - title: "MDN: Using microtasks in JavaScript with queueMicrotask()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
  - title: "Node.js: The event loop, timers, and process.nextTick"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
resources:
  - title: "MDN: In depth — microtasks and the JavaScript runtime environment"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide/In_depth
    kind: reference
    note: "The precise rule that the microtask queue is processed to empty at the end of each task, and that microtasks added during processing are handled in the same pass. The exact behavior this lesson's second example demonstrates."
  - title: "MDN: Promise.prototype.then()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then
    kind: docs
    note: "How `then` schedules its callback as a microtask when the promise settles. The mechanism behind every ordering shown here."
---

## A second queue, with priority

Timers queue macrotasks, and the previous lesson watched them wait for an empty stack. Promises settle differently. When a promise resolves, the callback you gave to `.then` is placed on a **microtask queue** — a separate line from the task queue, and a higher-priority one. The runtime's rule:

> After the current task finishes (and after the first run of the top-level synchronous code), drain the **entire** microtask queue before taking the next task off the macrotask queue.

So a promise callback and a timer callback are not peers. The microtask runs first, every time, even if the timer's delay is `0`:

```console runnable
$ mkdir -p ~/lab/the-event-loop/microtasks

$ cd ~/lab/the-event-loop/microtasks

$ cat > order.ts <<'EOF'
console.log("start")
setTimeout(() => console.log("timeout"), 0)
Promise.resolve().then(() => console.log("promise"))
console.log("end")
EOF

$ node order.ts
start
end
promise
timeout
```

The two synchronous lines (`start`, `end`) run first, as always. Then the stack is empty and the runtime looks for work. It does **not** go straight to the timer: it first drains the microtask queue, which holds the promise callback, so `promise` prints. Only once the microtask queue is empty does it take the timer task and print `timeout`. A resolved promise always jumps ahead of a pending timer.

```quiz
id: mp-priority
question: "Why does `promise` print before `timeout` even though both were scheduled with the stack already clearing?"
options:
  - text: "Promise callbacks go on the microtask queue, which is drained completely after each task and before the next macrotask; timers are macrotasks"
    correct: true
  - "The promise resolved faster than the 0 ms timer"
  - "`console.log` inside a promise is synchronous"
  - "Timers always run last in the file"
explain: "There are two queues. The microtask queue (promises) is emptied between tasks, before any macrotask (timer) is taken. So the promise callback runs ahead of the timer every time."
```

## Drained to empty, including latecomers

"Drain the entire microtask queue" is stronger than it sounds. If a microtask, while running, schedules *another* microtask, that new one is also run in the same draining pass — before the runtime moves on to the next task. The microtask queue is emptied all the way to the bottom, not just the items that were waiting when draining began:

```console runnable
$ cat > drain.ts <<'EOF'
setTimeout(() => console.log("timeout"), 0)
Promise.resolve().then(() => {
  console.log("microtask 1")
  Promise.resolve().then(() => console.log("microtask 2, queued inside 1"))
})
console.log("sync")
EOF

$ node drain.ts
sync
microtask 1
microtask 2, queued inside 1
timeout
```

`sync` runs, the stack clears, and draining begins. `microtask 1` runs and, while running, queues `microtask 2`. Because the queue is drained to empty, `microtask 2` runs in this same pass — still before the timer. Only when no microtask remains does `timeout`, the macrotask, finally run. This is why a long chain of `.then` callbacks all finish before any timer: each `then` queues the next as a microtask, and the whole chain drains in one go. It is also how a runaway microtask loop can starve the task queue forever — the loop never lets the runtime reach the next macrotask.

```quiz
id: mp-drain
question: "A microtask schedules another microtask while it runs. When does that second microtask run, relative to a `setTimeout(…, 0)` queued earlier?"
options:
  - text: "Before the timer — the microtask queue is drained to empty, so microtasks added during draining still run before the next macrotask"
    correct: true
  - "After the timer — anything added during draining waits for the next round"
  - "At the same time as the timer, on another thread"
  - "It never runs"
explain: "Draining continues until the microtask queue is empty, including items added mid-drain. The timer, a macrotask, waits until there are no microtasks left at all."
```

```mistakes
- **Treating promises and timers as the same queue.** They are two queues. Microtasks (promises, `queueMicrotask`) are drained fully between tasks; macrotasks (timers, I/O) wait their turn after.
- **Thinking `Promise.resolve().then(fn)` runs `fn` synchronously.** `fn` is always deferred to the microtask queue, after the current synchronous code — never inline.
- **Assuming a 0 ms timer can beat a promise.** It cannot. The microtask queue is emptied before any macrotask, regardless of the timer's delay.
- **Writing an endless microtask chain.** A microtask that always queues another never lets the task queue advance, starving timers and I/O. Break the chain or hand off to a macrotask.
```

## Practice

```task
id: mp-before-timer
title: Promise beats timer
goal: |
  Work in `~/lab/the-event-loop/microtasks`. Write `race.ts` that: schedules a `setTimeout` at `0` ms printing `"macrotask"`, attaches a `.then` to `Promise.resolve()` printing `"microtask"`, and prints `"synchronous"` directly.

  Because the microtask queue drains before the timer, the output must be:

  ```
  synchronous
  microtask
  macrotask
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/microtasks
hints:
  - 'Order in the file: the `setTimeout`, then the `Promise.resolve().then(...)`, then `console.log("synchronous")`.'
  - 'The synchronous line runs first regardless of where it sits.'
  - 'The promise callback (microtask) runs before the timer callback (macrotask).'
checks:
  - name: The promise microtask runs before the timer macrotask
    run: cd /home/learner/lab/the-event-loop/microtasks && node race.ts
    expect: |
      synchronous
      microtask
      macrotask
solution: |
  cd ~/lab/the-event-loop/microtasks
  cat > race.ts <<'EOF'
  setTimeout(() => console.log("macrotask"), 0)
  Promise.resolve().then(() => console.log("microtask"))
  console.log("synchronous")
  EOF
  node race.ts
```

```task
id: mp-chain-drains
title: A whole chain drains first
goal: |
  Still in `~/lab/the-event-loop/microtasks`, write `chain.ts` that schedules a `setTimeout` at `0` ms printing `"timer"`, then builds a chain of three `.then` callbacks on `Promise.resolve()` printing `"a"`, `"b"`, `"c"` in order, and prints `"go"` synchronously.

  Because each `.then` queues the next as a microtask and the queue drains to empty before the timer, the output must be:

  ```
  go
  a
  b
  c
  timer
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/microtasks
hints:
  - 'Chain with `.then(() => console.log("a")).then(() => console.log("b")).then(() => console.log("c"))`.'
  - 'The `setTimeout` callback prints `"timer"`; put the `console.log("go")` as a plain synchronous line.'
  - 'All three chained microtasks run before the macrotask timer.'
checks:
  - name: The full promise chain runs before the timer
    run: cd /home/learner/lab/the-event-loop/microtasks && node chain.ts
    expect: |
      go
      a
      b
      c
      timer
solution: |
  cd ~/lab/the-event-loop/microtasks
  cat > chain.ts <<'EOF'
  setTimeout(() => console.log("timer"), 0)
  Promise.resolve()
    .then(() => console.log("a"))
    .then(() => console.log("b"))
    .then(() => console.log("c"))
  console.log("go")
  EOF
  node chain.ts
```
