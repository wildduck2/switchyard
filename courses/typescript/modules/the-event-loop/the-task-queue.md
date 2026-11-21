---
id: the-task-queue
title: "The task queue"
summary: "Work that cannot run now, such as a timer that has not elapsed or an I/O result that has not arrived, does not block the thread. Its callback is placed on a task queue and runs later, one whole callback at a time, only once the call stack is empty. This lesson schedules timers with `setTimeout`, watches their callbacks wait behind the synchronous code that is already running and sees that two timers with the same delay fire in the order in which they were registered. That is a first look at the loop that drives the whole runtime."
minutes: 24
objectives:
  - "Describe a task as a callback queued to run when the stack is empty"
  - "Schedule a callback with `setTimeout`, and know that `0` is a minimum, not an exact delay"
  - "Explain why synchronous code always finishes before any queued task"
  - "Predict the order of two timers with the same delay, where the first registered runs first"
sources:
  - title: "MDN: Window setTimeout() Method"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/setTimeout
  - title: "Node.js Learn: The Node.js Event Loop"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
  - title: "MDN: JavaScript Execution Model (Job Queue and Event Loop)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Execution_model#job_queue_and_event_loop
resources:
  - title: "MDN: Window setTimeout() Method (Reasons for Longer Delays Than Specified)"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/setTimeout#reasons_for_longer_delays_than_specified
    kind: reference
    note: "Why a timer can fire later than its delay in a browser, such as the 4 ms floor for deeply nested timeouts and the throttling of timers in background tabs."
  - title: "Node.js: Timers (setTimeout)"
    url: https://nodejs.org/api/timers.html#settimeoutcallback-delay-args
    kind: docs
    note: "The Node reference for `setTimeout`, including the rule that a delay below 1 becomes 1, and for `clearTimeout`, which cancels a timer before its callback runs."
---

## Queued work waits for an empty stack

The call stack runs one thing at a time. So what happens to work that is meant to run later, after a delay or when a file finishes loading? It cannot run on the busy stack, and the thread will not stop to wait for it. Instead its callback is put on a *task queue*, and the callbacks on it are called *tasks*, or sometimes *macrotasks*. One rule ties the queue to the stack, and it has no exceptions:

> The runtime takes the next callback off the task queue only when the call stack is completely empty, and then runs that whole callback to completion before taking another.

`setTimeout(callback, delay)` is the simplest way to put something on that queue. It registers `callback` to run as a task once at least `delay` milliseconds have passed. Here two timers are scheduled in the middle of synchronous code:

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

The two `console.log` lines that sit directly in the script run first, because they are synchronous and on the stack right now. The two timer callbacks, even at `0` milliseconds, run only after the synchronous code of the script has finished and the stack is empty. The queue held the callbacks until there was nothing left to run.

## Zero does not mean now

The `0` in `setTimeout(fn, 0)` looks like "run immediately", but it is not. It means "queue this callback, and run it no sooner than zero milliseconds from now, once the stack is clear." A timer can fire only between tasks, never in the middle of one. So synchronous code always runs first, even when the timer was scheduled first:

```console runnable
$ cat > zero.ts <<'EOF'
setTimeout(() => console.log("timer, even though it was scheduled first"), 0)
console.log("sync code runs first")
EOF

$ node zero.ts
sync code runs first
timer, even though it was scheduled first
```

The timer was the first line in the file, yet its callback printed last. Scheduling is not running, because `setTimeout` only registers the timer, and its callback is queued once the delay has passed. The delay is also a minimum, not a guarantee. Node raises any delay below `1` to `1`, so `setTimeout(fn, 0)` is a 1 ms timer, and no timer fires while the stack is busy. A `setTimeout(fn, 0)` scheduled before a long computation waits for that whole computation, as the blocking-the-loop lesson shows.

```quiz
id: tq-zero
question: "What does the `0` in `setTimeout(fn, 0)` request?"
options:
  - text: "Queue `fn` as a task and run it no sooner than 0 ms from now, once the call stack is empty, not immediately"
    correct: true
  - "Run `fn` right now, before the next line, because a zero delay skips the queue"
  - "Run `fn` on a background thread in parallel, because timers have their own thread"
  - "Cancel any timer scheduled earlier, because `0` resets the timer list"
explain: "`setTimeout` only schedules. The delay is a minimum, and a queued task runs only between tasks when the stack is clear, so synchronous code that is still running always goes first."
```

## Same delay, first in, first out

Timers with the same delay run in the order in which they were registered. In the first example, `timer A` was scheduled before `timer B`, both at `0`, and `A` ran before `B`. The task queue is first in, first out, the opposite of the last-in, first-out call stack. Keep the two apart. The stack finishes the most recent call first, and the queue serves the oldest waiting task first.

Each task also runs to completion on its own. When the callback of `timer A` runs, it gets the whole stack to itself and finishes before the callback of `timer B` is taken off the queue. A task never stops halfway to let another run.

```quiz
id: tq-fifo
question: "Two timers are set with the same delay, `setTimeout(a, 0)` and then `setTimeout(b, 0)`. In what order do their callbacks run?"
options:
  - text: "`a` and then `b`, because the task queue is first in, first out, so the one registered first runs first"
    correct: true
  - "`b` and then `a`, because the last one scheduled runs first, as on the call stack"
  - "Whichever finishes its work faster, because the queue sorts by running time"
  - "In random order, because timers with equal delays race each other"
explain: "The task queue is first in, first out. With equal delays both are ready at the same time, so they run in the order in which they were registered, `a` before `b`. The call stack is last in, first out, and the queue is not."
```

```mistakes
- **Reading `setTimeout(fn, 0)` as "run now".** It queues `fn` to run after the current synchronous work and after the minimum delay. It never runs before the stack clears.
- **Expecting an exact delay.** The delay is a minimum. A busy stack, nested timeouts in a browser and the raising of tiny delays all push the real time later.
- **Thinking a timer interrupts running code.** A task can start only between tasks. Nothing interrupts a callback that is already on the stack.
- **Mixing up stack and queue order.** The call stack runs the newest call first, and the task queue runs the oldest task first.
```

## Practice

```task
id: tq-order
title: Sync before tasks
goal: |
  Work in `~/lab/the-event-loop/task-queue`. Write `later.ts` with three statements, in this order:

  - A `console.log` that prints `first`.
  - A `setTimeout` with a delay of `0` whose callback prints `third`.
  - A `console.log` that prints `second`.

  Because the timer callback waits for the stack to clear, the output of `node later.ts` must be exactly:

  ```
  first
  second
  third
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/task-queue
hints:
  - 'Print `"first"`, call `setTimeout(() => console.log("third"), 0)` and then print `"second"`.'
  - 'The two synchronous `console.log` calls run before the queued callback.'
  - '`"third"` is last because its callback runs only once the stack is empty.'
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
  Work in `~/lab/the-event-loop/task-queue`. Write `twins.ts` with three `setTimeout` calls, all with a delay of `0`, registered in this order:

  - One whose callback prints `one`.
  - One whose callback prints `two`.
  - One whose callback prints `three`.

  Print nothing synchronously. Because the task queue is first in, first out, the output of `node twins.ts` must be exactly:

  ```
  one
  two
  three
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/task-queue
hints:
  - 'Write three separate `setTimeout(() => console.log(...), 0)` calls, in order.'
  - 'With equal delays, they run in the order in which you registered them.'
  - 'Write no synchronous `console.log`, so that only the three timer callbacks print.'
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
