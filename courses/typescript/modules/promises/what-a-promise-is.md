---
id: what-a-promise-is
title: "What a promise is"
summary: "A promise is an object that stands in for a value you do not have yet — it is always in one of three states, `pending`, `fulfilled` or `rejected`, and once it settles into one of the last two it is frozen there forever. This lesson shows the three states on a real promise, watches one move from pending to fulfilled, and explains the microtask queue: the reason a `.then` callback always runs after the current synchronous code but before any `setTimeout`, no matter how short the timer."
minutes: 24
objectives:
  - "Name the three states of a promise and know which two are final"
  - "Watch a promise move from pending to fulfilled"
  - "Read how `console.log` prints a pending, fulfilled and rejected promise"
  - "Explain that a settled promise never changes state or value again"
  - "Order a `.then` callback ahead of a `setTimeout(0)` using the microtask queue"
sources:
  - title: "MDN: Using promises"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Using_promises
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
  - title: "MDN: In depth — microtasks and the JavaScript runtime environment"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide/In_depth
resources:
  - title: "MDN: Microtask guide"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTML_DOM_API/Microtask_guide
    kind: docs
    note: "The short version of why a promise callback runs before a timer: settled promises queue their reactions on the microtask queue, which drains completely between macrotasks. The module [[the-event-loop]] takes this apart in full."
  - title: "TC39: Promise objects (ECMAScript specification)"
    url: https://tc39.es/ecma262/#sec-promise-objects
    kind: reference
    note: "The authoritative state machine: a promise is `pending` until it is resolved or rejected, after which it is settled and its `[[PromiseState]]` and `[[PromiseResult]]` never change."
---

## A value that is not here yet

Most of the values you have worked with are present the moment you name them: a `number` is a number, a `string` is a string. A **promise** is different. It is an object that represents a value that will exist *later* — the result of reading a file, answering a network request, or waiting for a timer. You can hold the promise now and attach code to run when the value finally arrives.

A promise is always in exactly one of three states:

| State | Meaning |
|-------|---------|
| `pending` | The work is not finished; there is no value yet. |
| `fulfilled` | The work succeeded; the promise now holds a value. |
| `rejected` | The work failed; the promise now holds a reason (usually an `Error`). |

A promise starts `pending`. It can move **once** — to `fulfilled` or to `rejected` — and then it is **settled**. A settled promise is frozen: its state and its value never change again. That one-way, one-time rule is what makes a promise safe to pass around and attach handlers to long after it has settled.

## Watching a promise settle

`console.log` prints a promise's current state, so you can see the transition directly. This promise is still pending when first logged, and fulfilled by the time its `.then` runs:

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

The first `console.log(p)` runs immediately, while the 10ms timer has not fired — so the promise is `Promise { <pending> }`. Ten milliseconds later the timer calls `resolve("done")`, which settles the promise to fulfilled. Now its `.then` callback runs, and logging the same promise shows `Promise { 'done' }` — fulfilled, holding the value `"done"`. The value is also handed to the callback as `value`.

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

`Promise.reject("nope")` builds a promise that is *already* rejected — it never passes through pending in any way you can observe. The `r.catch(() => {})` is there only to mark the rejection as handled (an unhandled rejection would print a warning); the `console.log` then shows `Promise { <rejected> 'nope' }`. `Promise.resolve(x)` is the matching shortcut for an already-fulfilled promise.

```quiz
id: wap-states
question: "How many times can a promise change state, and which states are final?"
options:
  - text: "Once — from `pending` to either `fulfilled` or `rejected`, both of which are final"
    correct: true
  - "As many times as you like, between all three states"
  - "Twice — `pending` to `fulfilled` to `rejected`"
  - "Never — the state is fixed when the promise is created"
explain: "A promise starts `pending` and settles exactly once, to `fulfilled` or `rejected`. Once settled it is frozen: a later `resolve` or `reject` call is simply ignored. That is why a promise is safe to hand out and attach handlers to at any time."
```

## The microtask that delivers the value

When a promise settles, its `.then` and `.catch` callbacks are not run immediately and not run on a timer. They are placed on the **microtask queue**, a special queue that the runtime drains completely as soon as the current synchronous code finishes — and always before it reaches to ordinary tasks like `setTimeout`. That ordering is guaranteed, so this program's output is deterministic:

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

Read the order. `"start"` and `"end"` print first because they are plain synchronous code — the whole script runs top to bottom before anything deferred happens. Then the microtask queue drains: `"microtask"` runs. Only after every microtask is done does the runtime take a task from the timer queue, so `"timer"` is last — even though the timer was `0` milliseconds. **A promise callback always beats a `setTimeout(0)`.** Keep that picture; the module [[the-event-loop]] builds the whole scheduler around it.

```quiz
id: wap-microtask
question: "In the program above, why does `\"microtask\"` print before `\"timer\"` even though the timer is `0`ms?"
options:
  - text: "Promise callbacks run on the microtask queue, which the runtime drains fully before it runs any timer task"
    correct: true
  - "`setTimeout(0)` actually waits several milliseconds, and the promise is faster"
  - "The promise was created before the timer, so it runs first"
  - "`console.log` inside a promise is synchronous"
explain: "Settled-promise reactions go on the microtask queue. The runtime empties that queue between tasks, before it picks up the next macrotask (such as a fired timer). So a promise callback always runs ahead of a `setTimeout`, regardless of the timer's delay."
```

```mistakes
- **Thinking a settled promise can change its mind.** Once a promise is fulfilled or rejected, later `resolve`/`reject` calls do nothing. The first settle wins and is permanent.
- **Expecting `.then` to run synchronously.** Even on an already-fulfilled promise, the callback is a microtask — it runs after the current synchronous code finishes, never in the middle of it.
- **Reading `Promise { <pending> }` as a bug.** It is not a bug; it is the promise's honest state at the moment you logged it. Log it again from inside `.then` to see it settled.
- **Assuming `setTimeout(0)` beats a promise.** It never does. Microtasks drain before any timer fires.
```

## Practice

```task
id: wap-settle
title: Watch a promise fulfil
goal: |
  Work in `~/lab/promises`. Write `later.ts` that creates a `Promise<number>` which resolves to `7` after a short `setTimeout`, logs the promise immediately (so you see it pending), and then in its `.then` logs the received value.

  The output must be exactly:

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
  - name: It logs the pending promise then the fulfilled value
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
  Still in `~/lab/promises`, write `race.ts` that logs `"sync"`, then queues a promise callback that logs `"micro"`, then a `setTimeout(0)` that logs `"macro"`.

  The output must be exactly:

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
  - 'Queue the macrotask with `setTimeout(() => console.log("macro"), 0)`.'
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
