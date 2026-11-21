---
id: what-a-promise-is
title: "What a promise is"
summary: "A promise is an object that stands in for a value you do not have yet. It is always in one of three states, `pending`, `fulfilled` or `rejected`, and once it settles into one of the last two it stays there for good. This lesson shows the three states on a real promise and watches one move from pending to fulfilled. It also explains the microtask queue, which is why a `.then` callback always runs after the current synchronous code but before any `setTimeout`, however short the timer."
minutes: 24
objectives:
  - "Name the three states of a promise and know which two are final"
  - "Watch a promise move from pending to fulfilled"
  - "Read how `console.log` prints a pending, a fulfilled and a rejected promise"
  - "Explain that a settled promise never changes state or value again"
  - "Order a `.then` callback ahead of a `setTimeout(0)` using the microtask queue"
sources:
  - title: "MDN: Using Promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
  - title: "MDN: Microtasks and the JavaScript Runtime Environment (In Depth)"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide/In_depth
resources:
  - title: "MDN: Using Microtasks in JavaScript with queueMicrotask()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide
    kind: docs
    note: "The short explanation of why a promise callback runs before a timer. Promise callbacks go on the microtask queue, which the runtime empties completely before it runs the next task."
  - title: "ECMAScript Specification: Promise Objects"
    url: https://tc39.es/ecma262/#sec-promise-objects
    kind: reference
    note: "The official definition of the states. A promise is `pending` until it is fulfilled or rejected, and after that it is settled, and its state and result never change."
---

## A value that is not here yet

Most of the values you have worked with are present the moment you name them. A `number` is a number, and a `string` is a string. A *promise* is different. It is an object that represents a value that will exist later, such as the result of reading a file, answering a network request or waiting for a timer. You can hold the promise now and attach code to run when the value arrives.

A promise is always in exactly one of three states:

| State | Meaning |
|-------|---------|
| `pending` | The work is not finished, and there is no value yet. |
| `fulfilled` | The work succeeded, and the promise now holds a value. |
| `rejected` | The work failed, and the promise now holds a reason, usually an `Error`. |

A promise starts `pending`. It can move once, to `fulfilled` or to `rejected`, and then it is *settled*. A settled promise never changes its state or its value again. Because of that rule, a promise is safe to pass around, and you can attach handlers to it long after it has settled.

## Watching a promise settle

`console.log` prints the current state of a promise, so you can watch the change happen. This promise is still pending when it is first logged, and fulfilled by the time its `.then` callback runs:

```console runnable
$ mkdir -p ~/lab/promises

$ cd ~/lab/promises

$ cat > states.ts <<'EOF'
const p = new Promise<string>((resolve) => {
  setTimeout(() => resolve("done"), 10)
})
console.log(p)
p.then((value) => {
  console.log(p)
  console.log("value:", value)
})
EOF

$ node states.ts
Promise { <pending> }
Promise { 'done' }
value: done
```

The first `console.log(p)` runs at once, before the 10 ms timer has fired, so the promise is `Promise { <pending> }`. Ten milliseconds later the timer calls `resolve("done")`, which fulfills the promise. Now its `.then` callback runs, and logging the same promise shows `Promise { 'done' }`, which means fulfilled with the value `"done"`. The value is also passed to the callback as `value`.

A rejected promise prints its state the same way, with the reason beside it:

```console runnable
$ cat > rejected-state.ts <<'EOF'
const r = Promise.reject("nope")
r.catch(() => {})
console.log(r)
EOF

$ node rejected-state.ts
Promise { <rejected> 'nope' }
```

`Promise.reject("nope")` builds a promise that is already rejected, so you never see it pending. The `r.catch(() => {})` is there only to mark the rejection as handled. Without it, Node ends the process with an `UnhandledPromiseRejection` error and exit status `1` once the script has run. The `console.log` then shows `Promise { <rejected> 'nope' }`. `Promise.resolve(x)` is the matching shortcut for a promise that is already fulfilled.

```quiz
id: wap-states
question: "How many times can a promise change state, and which states are final?"
options:
  - text: "Once, from `pending` to either `fulfilled` or `rejected`, because both of those states are final"
    correct: true
  - "As many times as you like, because each `resolve` or `reject` call moves it"
  - "Twice, from `pending` to `fulfilled` and then to `rejected`, because a later error can still reject it"
  - "Never, because the state is fixed when the promise is created"
explain: "A promise starts `pending` and settles exactly once, to `fulfilled` or `rejected`. After that, a later `resolve` or `reject` call is ignored. That is why a promise is safe to pass around and attach handlers to at any time."
```

## The microtask that delivers the value

When a promise settles, its `.then` and `.catch` callbacks do not run at once, and they do not run on a timer either. They are placed on the *microtask queue*, a separate queue that the runtime empties completely as soon as the current synchronous code finishes, and always before it moves on to ordinary tasks such as a `setTimeout` callback. That order is guaranteed, so the output of this program is always the same:

```console runnable
$ cat > order.ts <<'EOF'
console.log("start")
Promise.resolve().then(() => console.log("microtask"))
setTimeout(() => console.log("timer"), 0)
console.log("end")
EOF

$ node order.ts
start
end
microtask
timer
```

Read the order. `start` and `end` print first because they are plain synchronous code, and the whole script runs from top to bottom before anything deferred happens. Then the microtask queue is emptied, and `microtask` prints. Only after every microtask is done does the runtime take a task from the timer queue, so `timer` is last, even though the timer was `0` milliseconds. A promise callback always runs before a `setTimeout(0)` callback. Keep that picture in mind, because [[the-event-loop]] builds the whole scheduler around it.

```quiz
id: wap-microtask
question: "In the program above, why does `\"microtask\"` print before `\"timer\"` even though the timer is `0`ms?"
options:
  - text: "Promise callbacks run on the microtask queue, which the runtime empties before it runs any timer task"
    correct: true
  - "`setTimeout(0)` waits several milliseconds, so the promise is faster"
  - "The promise was created before the timer, so it runs first"
  - "`console.log` inside a promise callback is synchronous, so it prints at once"
explain: "The callbacks of a settled promise go on the microtask queue. The runtime empties that queue before it picks up the next task, such as a timer that has fired. So a promise callback always runs before a `setTimeout` callback, whatever the delay of the timer."
```

```mistakes
- **Thinking a settled promise can change.** Once a promise is fulfilled or rejected, later `resolve` or `reject` calls do nothing. The first one wins for good.
- **Expecting `.then` to run synchronously.** Even on a promise that is already fulfilled, the callback is a microtask. It runs after the current synchronous code finishes, never in the middle of it.
- **Reading `Promise { <pending> }` as a bug.** It is not a bug. It is the state of the promise at the moment you logged it. Log it again from inside `.then` to see it settled.
- **Assuming a `setTimeout(0)` callback runs before a promise callback.** It never does, because the microtask queue is emptied before any timer callback runs.
```

## Practice

```task
id: wap-settle
title: Watch a promise fulfill
goal: |
  Work in `~/lab/promises`. Write `later.ts` with three parts:

  - A `Promise<number>` named `p` that resolves to `7` after a short `setTimeout`.
  - A `console.log(p)` right after it, which shows the promise pending.
  - A `.then` callback on `p` that prints `got:` followed by the value.

  The output of `node later.ts` must be exactly:

  ```
  Promise { <pending> }
  got: 7
  ```
setup: |
  mkdir -p /home/learner/lab/promises
hints:
  - 'Use `new Promise<number>((resolve) => { setTimeout(() => resolve(7), 10) })`.'
  - 'Log the promise with `console.log(p)` on the line right after you create it.'
  - 'In `.then`, print with `console.log("got:", value)`.'
checks:
  - name: It logs the pending promise and then the value
    run: cd /home/learner/lab/promises && node later.ts
    expect: |
      Promise { <pending> }
      got: 7
solution: |
  cd ~/lab/promises
  cat > later.ts <<'EOF'
  const p = new Promise<number>((resolve) => {
    setTimeout(() => resolve(7), 10)
  })
  console.log(p)
  p.then((value) => {
    console.log("got:", value)
  })
  EOF
  node later.ts
```

```task
id: wap-order
title: Prove the microtask wins
goal: |
  Work in `~/lab/promises`. Write `race.ts` with three lines in this order:

  - A `console.log` call that prints `sync`.
  - A promise callback that prints `micro`.
  - A `setTimeout` with a delay of `0` whose callback prints `macro`.

  The output of `node race.ts` must be exactly:

  ```
  sync
  micro
  macro
  ```
setup: |
  mkdir -p /home/learner/lab/promises
hints:
  - 'Log `"sync"` first as plain code.'
  - 'Queue the microtask with `Promise.resolve().then(() => console.log("micro"))`.'
  - 'Queue the timer task with `setTimeout(() => console.log("macro"), 0)`.'
checks:
  - name: The microtask prints before the timer
    run: cd /home/learner/lab/promises && node race.ts
    expect: |
      sync
      micro
      macro
solution: |
  cd ~/lab/promises
  cat > race.ts <<'EOF'
  console.log("sync")
  Promise.resolve().then(() => console.log("micro"))
  setTimeout(() => console.log("macro"), 0)
  EOF
  node race.ts
```
