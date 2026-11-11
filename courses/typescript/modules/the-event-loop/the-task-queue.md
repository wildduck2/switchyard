---
id: the-task-queue
title: "The task queue"
summary: "Work that cannot run now — a timer that has not elapsed, an I/O result that has not arrived — does not block the thread; its callback is placed on a task queue and run later, one whole callback at a time, only once the call stack is empty. This lesson schedules timers with `setTimeout`, watches every one of their callbacks wait behind the synchronous code that is already running, and sees that two timers of the same delay fire in the order they were registered — the first glimpse of the loop that drives the whole runtime."
minutes: 24
objectives:
  - "Describe a task (macrotask) as a callback queued to run when the stack is empty"
  - "Schedule a callback with `setTimeout` and know `0` is a minimum, not an exact delay"
  - "Explain why synchronous code always finishes before any queued task"
  - "Predict the order of two same-delay timers (first registered, first run)"
sources:
  - title: "MDN: setTimeout()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/setTimeout
  - title: "Node.js: The event loop, timers, and process.nextTick"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
  - title: "MDN: Event loop"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#event_loop
resources:
  - title: "MDN: setTimeout — reasons for delays longer than specified"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/setTimeout#reasons_for_delays_longer_than_specified
    kind: reference
    note: "Why a `setTimeout(fn, 0)` callback almost never runs in zero milliseconds — the minimum-delay clamping and the rule that it still waits for the stack to clear. The reference for this lesson's central caveat."
  - title: "MDN: clearTimeout()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/clearTimeout
    kind: docs
    note: "Cancelling a scheduled timer before its callback runs, using the handle `setTimeout` returns. The companion to scheduling one."
---

## Queued work waits for an empty stack

The call stack runs one thing at a time, so what happens to work that is meant for "later" — after a delay, or when a file finishes loading? It cannot run on the busy stack, and the thread will not stop to wait for it. Instead its callback is put on a **task queue** (the tasks are also called *macrotasks*). The rule that ties the queue to the stack is simple and absolute:

> The runtime takes the next callback off the task queue only when the call stack is completely empty, and then runs that whole callback to completion before taking another.

`setTimeout(callback, delay)` is the plainest way to put something on that queue: it registers `callback` to run as a task once at least `delay` milliseconds have passed. Here two timers are scheduled in the middle of synchronous code:

```console runnable
$ mkdir -p ~/lab/the-event-loop/task-queue

$ cd ~/lab/the-event-loop/task-queue

$ cat > tasks.ts <<'EOF'
console.log("sync 1")
setTimeout(() => console.log("timer A"), 0)
setTimeout(() => console.log("timer B"), 0)
console.log("sync 2")
EOF

$ node tasks.ts
sync 1
sync 2
timer A
timer B
```

Both `console.log` lines that sit directly in the script run first — they are synchronous, on the stack right now. The two timer callbacks, even at `0` milliseconds, only run after the script's synchronous code has finished and the stack is empty. The queue did its job: it held the callbacks until there was nothing left to run.

## Zero does not mean now

The `0` in `setTimeout(fn, 0)` is a tempting lie. It does **not** mean "run immediately" — it means "queue this callback, and run it no *sooner* than zero milliseconds from now, once the stack is clear." A timer can only fire between tasks, never in the middle of one. So synchronous code always wins, even when the timer was scheduled first:

```console runnable
$ cat > zero.ts <<'EOF'
setTimeout(() => console.log("timer, even though it was scheduled first"), 0)
console.log("sync code runs first")
EOF

$ node zero.ts
sync code runs first
timer, even though it was scheduled first
```

The timer was the first line in the file, yet its callback printed last. Scheduling is not running: `setTimeout` only *enqueues*. The actual delay is also a minimum, not a promise — the runtime clamps very small delays and will not fire a timer while the stack is busy, so a `setTimeout(fn, 0)` inside a long computation waits for that computation (the blocking lesson shows this biting hard).

```quiz
id: tq-zero
question: "What does the `0` in `setTimeout(fn, 0)` actually request?"
options:
  - text: "Queue `fn` as a task and run it no sooner than 0 ms from now, once the call stack is empty — not immediately"
    correct: true
  - "Run `fn` right now, before the next line"
  - "Run `fn` on a background thread in parallel"
  - "Cancel any previously scheduled timer"
explain: "`setTimeout` only enqueues. The delay is a minimum, and a queued task runs only between tasks when the stack is clear, so synchronous code that is still running always goes first."
```

## Same delay, first in first out

When several timers come due together, the queue is ordered: callbacks run in the order they were registered. In the first example `timer A` was scheduled before `timer B`, both at `0`, and `A` ran before `B`. The task queue is first-in-first-out, the opposite discipline from the last-in-first-out call stack. Keep the two straight: the **stack** unwinds the most recent call first; the **queue** serves the oldest waiting task first.

Each task also runs to completion on its own — when `timer A`'s callback runs, it gets the whole stack to itself and finishes entirely before `timer B`'s callback is taken off the queue. A task is never half-run.

```quiz
id: tq-fifo
question: "Two timers are set with the same delay: `setTimeout(a, 0)` then `setTimeout(b, 0)`. In what order do their callbacks run?"
options:
  - text: "`a` then `b` — the task queue is first-in-first-out, so the one registered first runs first"
    correct: true
  - "`b` then `a` — like the call stack, the last one scheduled runs first"
  - "Whichever finishes its work faster"
  - "The order is random"
explain: "The task queue is FIFO. With equal delays both are ready at the same time, so they run in registration order: `a` before `b`. (The call stack is LIFO; the queue is not.)"
```

```mistakes
- **Reading `setTimeout(fn, 0)` as 'run now'.** It queues `fn` to run after the current synchronous work and after the minimum delay. It never runs before the stack clears.
- **Expecting an exact delay.** The delay is a floor. A busy stack, nested timeouts, and small-delay clamping all push the real time later.
- **Thinking a timer interrupts running code.** A task can only start between tasks. Nothing preempts a callback that is already on the stack.
- **Mixing up stack and queue order.** The call stack is LIFO (newest call first); the task queue is FIFO (oldest task first).
```

## Practice

```task
id: tq-order
title: Sync before tasks
goal: |
  Work in `~/lab/the-event-loop/task-queue`. Write `later.ts` that prints `"first"`, then schedules a `setTimeout` at `0` ms whose callback prints `"third"`, then prints `"second"` synchronously.

  Because the timer callback waits for the stack to clear, the output must be:

  ```
  first
  second
  third
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/task-queue
hints:
  - 'Print `"first"`, then call `setTimeout(() => console.log("third"), 0)`, then print `"second"`.'
  - 'The two synchronous `console.log` calls run before the queued callback.'
  - '`"third"` is last because its callback only runs once the stack is empty.'
checks:
  - name: The queued callback runs after both synchronous lines
    run: cd /home/learner/lab/the-event-loop/task-queue && node later.ts
    expect: |
      first
      second
      third
solution: |
  cd ~/lab/the-event-loop/task-queue
  cat > later.ts <<'EOF'
  console.log("first")
  setTimeout(() => console.log("third"), 0)
  console.log("second")
  EOF
  node later.ts
```

```task
id: tq-two-timers
title: Two timers in registration order
goal: |
  Still in `~/lab/the-event-loop/task-queue`, write `twins.ts` that schedules three `setTimeout` callbacks, all with delay `0`, printing `"one"`, `"two"`, and `"three"` in that registration order. Do not print anything synchronously.

  Because the task queue is first-in-first-out, the output must be:

  ```
  one
  two
  three
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/task-queue
hints:
  - 'Three separate `setTimeout(() => console.log(...), 0)` calls, in order.'
  - 'Equal delays means they run in the order you registered them.'
  - 'No synchronous `console.log` — only the three timer callbacks print.'
checks:
  - name: Same-delay timers fire in registration order
    run: cd /home/learner/lab/the-event-loop/task-queue && node twins.ts
    expect: |
      one
      two
      three
solution: |
  cd ~/lab/the-event-loop/task-queue
  cat > twins.ts <<'EOF'
  setTimeout(() => console.log("one"), 0)
  setTimeout(() => console.log("two"), 0)
  setTimeout(() => console.log("three"), 0)
  EOF
  node twins.ts
```
