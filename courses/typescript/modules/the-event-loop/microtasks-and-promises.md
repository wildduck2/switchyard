---
id: microtasks-and-promises
title: "Microtasks and promises"
summary: "Promise callbacks do not go on the task queue with timers. They go on a separate microtask queue with a higher priority, which the runtime empties after every task and after the first run of synchronous code, before it touches another timer. This lesson shows a promise callback running before a zero-delay timer every time. It then proves that the microtask queue is emptied completely, including microtasks that other microtasks add while it runs, so a chain of `.then` callbacks finishes before the next task gets a turn."
minutes: 25
objectives:
  - "Tell the microtask queue apart from the task queue"
  - "Explain why the callback of a resolved promise runs before a `setTimeout(fn, 0)` callback"
  - "State that the microtask queue is emptied completely between tasks"
  - "Predict that microtasks queued while the queue is being emptied still run before the next task"
sources:
  - title: "MDN: Using Microtasks in JavaScript with queueMicrotask()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
  - title: "Node.js Learn: The Node.js Event Loop"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
resources:
  - title: "MDN: Microtasks and the JavaScript Runtime Environment (In Depth)"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide/In_depth
    kind: reference
    note: "The rule that every microtask runs whenever a task exits, until the queue is empty, and that microtasks added along the way run before the next task. The second example in this lesson shows that rule."
  - title: "MDN: Promise.prototype.then()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/then
    kind: docs
    note: "The reference for `then`, whose callbacks run as microtasks once the promise settles. Every ordering in this lesson comes from that."
---

## A second queue, with priority

Timers queue tasks, and the previous lesson watched them wait for an empty stack. Promises work differently. When a promise resolves, the callback you gave to `.then` is placed on the *microtask queue*, a separate queue from the task queue with a higher priority. The runtime follows one rule:

> After the current task finishes, and after the first run of the top-level synchronous code, run every callback on the microtask queue before taking the next task off the task queue.

So a promise callback and a timer callback are not equals. The microtask runs first, every time, even if the delay of the timer is `0`:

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

The two synchronous lines, `start` and `end`, run first, as always. Then the stack is empty and the runtime looks for work. It does not go straight to the timer. It first empties the microtask queue, which holds the promise callback, so `promise` prints. Only once the microtask queue is empty does it take the timer task and print `timeout`. A promise callback that is already queued always runs before the next timer.

```quiz
id: mp-priority
question: "Why does `promise` print before `timeout`, even though the timer was scheduled first?"
options:
  - text: "Promise callbacks go on the microtask queue, which is emptied after each task and before the next one, and timers are tasks"
    correct: true
  - "The promise resolved faster than the 0 ms timer, because resolving takes no time"
  - "`console.log` inside a promise callback is synchronous, because it runs on the main thread"
  - "Timers always run after the last line of the file, because they are hoisted to the end"
explain: "There are two queues. The microtask queue, where promise callbacks go, is emptied between tasks, before any task such as a timer is taken. So the promise callback runs ahead of the timer every time."
```

## Emptied completely, including new arrivals

"Run every callback on the microtask queue" is stronger than it sounds. If a microtask schedules another microtask while it runs, the new one also runs in the same pass, before the runtime moves on to the next task. The microtask queue is emptied completely, not only of the callbacks that were waiting when the pass began:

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

`sync` runs, the stack clears, and the microtask pass begins. `microtask 1` runs and, while it runs, queues `microtask 2`. Because the queue is emptied completely, `microtask 2` runs in this same pass, still before the timer. Only when no microtask remains does `timeout`, the task, run. This is why a long chain of `.then` callbacks finishes before any timer. When one callback in the chain returns, it resolves the next promise, which queues the next callback as a microtask, so the whole chain runs in one pass. It is also how a microtask loop that never ends can starve the task queue forever, because the runtime never reaches the next task.

```quiz
id: mp-drain
question: "A microtask schedules another microtask while it runs. When does that second microtask run, compared with a `setTimeout(fn, 0)` callback queued earlier?"
options:
  - text: "Before the timer, because the microtask queue is emptied completely, so microtasks added during the pass still run before the next task"
    correct: true
  - "After the timer, because anything added during the pass waits for the next round"
  - "At the same time as the timer, because the two queues run on separate threads"
  - "Never, because a microtask cannot schedule another one"
explain: "The pass continues until the microtask queue is empty, including callbacks added during the pass. The timer, a task, waits until there are no microtasks left at all."
```

```mistakes
- **Treating promises and timers as the same queue.** They are two queues. Microtasks, such as promise callbacks and `queueMicrotask` callbacks, run completely between tasks, and tasks such as timers and I/O callbacks wait their turn after them.
- **Thinking `Promise.resolve().then(fn)` runs `fn` synchronously.** `fn` always waits on the microtask queue until the current synchronous code has finished, and never runs inline.
- **Assuming a 0 ms timer can run before a queued promise callback.** It cannot. The microtask queue is emptied before any task, whatever the delay of the timer.
- **Writing an endless microtask chain.** A microtask that always queues another never lets the task queue move, which starves timers and I/O. Break the chain or hand the work to a task.
```

## Practice

```task
id: mp-before-timer
title: Promise beats timer
goal: |
  Work in `~/lab/the-event-loop/microtasks`. Write `race.ts` with three statements, in this order:

  - A `setTimeout` with a delay of `0` whose callback prints `macrotask`.
  - A `.then` on `Promise.resolve()` whose callback prints `microtask`.
  - A `console.log` that prints `synchronous`.

  Because the microtask queue is emptied before the timer runs, the output of `node race.ts` must be exactly:

  ```
  synchronous
  microtask
  macrotask
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/microtasks
hints:
  - 'In the file, write the `setTimeout` first, then the `Promise.resolve().then(...)` and then `console.log("synchronous")`.'
  - 'The synchronous line runs first wherever it sits.'
  - 'The promise callback, a microtask, runs before the timer callback, a task.'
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
title: A whole chain runs first
goal: |
  Work in `~/lab/the-event-loop/microtasks`. Write `chain.ts` with three statements, in this order:

  - A `setTimeout` with a delay of `0` whose callback prints `timer`.
  - A chain of three `.then` callbacks on `Promise.resolve()` that print `a`, `b` and `c`, in that order.
  - A `console.log` that prints `go`.

  Each callback in the chain queues the next as a microtask, and the queue is emptied before the timer runs, so the output of `node chain.ts` must be exactly:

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
  - 'The `setTimeout` callback prints `"timer"`, and `console.log("go")` is a plain synchronous line.'
  - 'All three chained microtasks run before the timer task.'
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
