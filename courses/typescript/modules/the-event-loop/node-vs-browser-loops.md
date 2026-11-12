---
id: node-vs-browser-loops
title: "Node versus browser loops"
summary: "The sync-then-microtasks-then-one-macrotask rule is the same in the browser and in Node, but Node adds machinery the browser does not have: `process.nextTick`, which jumps ahead of even promise microtasks, and `setImmediate`, a macrotask tied to Node's phase-based loop. This lesson probes which scheduling globals exist in Node, shows `process.nextTick` beating a promise inside a normal callback, and flags the one genuinely surprising case — a top-level `process.nextTick` in an ES module — so you are never caught out by an ordering you did not expect."
minutes: 26
objectives:
  - "List the scheduling globals Node has that the browser does not (`process.nextTick`, `setImmediate`)"
  - "Order `process.nextTick` ahead of promise microtasks inside a callback"
  - "Know that `setImmediate` is a Node macrotask with no browser equivalent"
  - "Recognise that a top-level `process.nextTick` in an ES module can run after promises"
sources:
  - title: "Node.js: The event loop, timers, and process.nextTick"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
  - title: "Node.js: Understanding process.nextTick()"
    url: https://nodejs.org/en/learn/asynchronous-work/understanding-processnexttick
  - title: "MDN: queueMicrotask()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/queueMicrotask
resources:
  - title: "Node.js: setImmediate() documentation"
    url: https://nodejs.org/api/timers.html#setimmediatecallback-args
    kind: reference
    note: "Node's `setImmediate`, a macrotask that runs in the loop's check phase after I/O — a timer-like primitive the browser does not have. The reference for this lesson's Node-only globals."
  - title: "MDN: process (Node global, via TypeScript types)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
    kind: docs
    note: "Background on global objects and why `process` is not one of them in the browser. In TypeScript, knowing about `process` at all requires the `@types/node` definitions."
---

## Same core, different extras

The event loop you have built up — run all synchronous code, drain the microtask queue, then take one macrotask — is the model both the browser and Node follow. Promises are microtasks in both. Timers are macrotasks in both. Code written to that rule orders the same way wherever it runs, which is most of what you need.

Node then adds two scheduling primitives the browser has no equivalent for. Probe which globals exist — this is Node, so they are all present:

```console runnable
$ mkdir -p ~/lab/the-event-loop/node-browser

$ cd ~/lab/the-event-loop/node-browser

$ cat > globals.ts <<'EOF'
console.log("process:", typeof process)
console.log("process.nextTick:", typeof process.nextTick)
console.log("setImmediate:", typeof setImmediate)
console.log("queueMicrotask:", typeof queueMicrotask)
console.log("setTimeout:", typeof setTimeout)
EOF

$ node globals.ts
process: object
process.nextTick: function
setImmediate: function
queueMicrotask: function
setTimeout: function
```

In a browser, `process` is `undefined` and `setImmediate` does not exist — `typeof process` would be `"undefined"`. Only `queueMicrotask`, `setTimeout`, and promises are common to both. `process.nextTick` and `setImmediate` are Node-only, and they sit at opposite ends of a turn: `nextTick` runs *before* promise microtasks, `setImmediate` runs as a *macrotask*.

> A note for TypeScript: the compiler only knows `process` and `setImmediate` exist if the `@types/node` definitions are installed. Without them, `tsc` reports `error TS2591: Cannot find name 'process'`. The code still *runs* under `node` (which strips the types), but type-checking Node globals needs those types — which is itself a reminder that they are a Node addition, not part of the language.

## process.nextTick jumps the queue

Node keeps a `process.nextTick` queue that it drains **before** the promise microtask queue at each turn. So inside a normal callback — a timer, an I/O handler — a `nextTick` callback runs ahead of a promise callback scheduled right next to it:

```console runnable
$ cat > nexttick.ts <<'EOF'
setTimeout(() => {
  console.log("timer fired")
  Promise.resolve().then(() => console.log("promise inside timer"))
  process.nextTick(() => console.log("nextTick inside timer"))
}, 0)
EOF

$ node nexttick.ts
timer fired
nextTick inside timer
promise inside timer
```

Inside the timer callback, `nextTick` was scheduled *after* the promise, yet it ran first. Node empties the `nextTick` queue before the promise microtask queue every turn, so `nextTick` has the highest priority of all — which is exactly why its docs warn against overusing it: a `nextTick` that reschedules itself starves promises and I/O even more aggressively than a microtask loop. Reach for it rarely; a promise microtask is the portable choice.

```quiz
id: nb-nexttick
question: "Inside a timer callback, a promise `.then` and a `process.nextTick` are scheduled in that order. Which runs first, and why?"
options:
  - text: "`process.nextTick` — Node drains its nextTick queue before the promise microtask queue on each turn"
    correct: true
  - "The promise — it was scheduled first, and microtasks are FIFO"
  - "They run in parallel on Node's thread pool"
  - "`setImmediate` runs before both"
explain: "Node processes the `process.nextTick` queue ahead of the promise microtask queue every turn, so `nextTick` runs first regardless of registration order. It is Node-specific and the highest priority of all."
```

## The one surprise: top-level nextTick in an ES module

There is a single case that trips people up. A bare `.ts` file run by `node` is an **ES module**, and Node evaluates an ES module through its promise-based loader. That means promise microtasks scheduled at the *top level* of the module can be serviced before the top-level `process.nextTick` queue — the reverse of the priority you just saw inside a callback:

```console
$ cat > toplevel.ts <<'EOF'
console.log("start")
setTimeout(() => console.log("timeout"), 0)
Promise.resolve().then(() => console.log("promise"))
queueMicrotask(() => console.log("queueMicrotask"))
process.nextTick(() => console.log("nextTick"))
console.log("end")
EOF

$ node toplevel.ts
start
end
promise
queueMicrotask
nextTick
timeout
```

At the module's top level, `promise` and `queueMicrotask` ran before `nextTick` — because the ES-module loader drives top-level evaluation through promises, so those microtasks settle first. The moment you are inside any ordinary callback (like the timer example above), the normal Node priority returns and `nextTick` leads again. The macrotask `timeout` is last in both. The practical takeaway: do not lean on `nextTick`-versus-promise ordering at the top level of a module — it depends on the module system. The robust facts never change: synchronous first, microtasks before macrotasks, timers last.

```quiz
id: nb-portable
question: "Which ordering fact holds the same in both the browser and Node, and inside callbacks and at the top level?"
options:
  - text: "Synchronous code runs first, then promise microtasks, then timer macrotasks"
    correct: true
  - "`process.nextTick` always runs before every promise"
  - "`setImmediate` always runs before `setTimeout`"
  - "Top-level `nextTick` always runs before top-level promises"
explain: "The sync → microtask → macrotask order is universal. `process.nextTick` and `setImmediate` are Node-only, and the top-level nextTick-vs-promise order even depends on the module system — so none of those are portable facts to rely on."
```

```mistakes
- **Assuming `process` and `setImmediate` exist everywhere.** They are Node-only. In a browser `process` is `undefined`; use `queueMicrotask` and `setTimeout`, which both have.
- **Relying on `process.nextTick` beating promises at the module top level.** In an ES module it can run after top-level promises. The reliable Node priority holds inside callbacks, not necessarily during module evaluation.
- **Overusing `process.nextTick`.** It is the highest priority queue; a self-rescheduling `nextTick` starves promises, timers and I/O. Prefer a promise microtask unless you specifically need Node's pre-promise slot.
- **Expecting `tsc` to know `process` without `@types/node`.** Node globals need those type definitions; otherwise it is `TS2591`, even though the code runs under `node`.
```

## Practice

```task
id: nb-globals
title: Probe the Node-only globals
goal: |
  Work in `~/lab/the-event-loop/node-browser`. Write `probe.ts` that prints the `typeof` of four scheduling globals, each on its own line, in this order: `process`, `setImmediate`, `queueMicrotask`, `setTimeout` — printing just the type string for each.

  Running under Node, every one is present, so the output must be:

  ```
  object
  function
  function
  function
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/node-browser
hints:
  - 'Print `typeof process` first — it is an object, not a function.'
  - 'The other three — `setImmediate`, `queueMicrotask`, `setTimeout` — are each `"function"` in Node.'
  - 'Use `console.log(typeof process)` style, one per line.'
checks:
  - name: The Node scheduling globals report their types
    run: cd /home/learner/lab/the-event-loop/node-browser && node probe.ts
    expect: |
      object
      function
      function
      function
solution: |
  cd ~/lab/the-event-loop/node-browser
  cat > probe.ts <<'EOF'
  console.log(typeof process)
  console.log(typeof setImmediate)
  console.log(typeof queueMicrotask)
  console.log(typeof setTimeout)
  EOF
  node probe.ts
```

```task
id: nb-nexttick-order
title: Give nextTick its priority
goal: |
  Still in `~/lab/the-event-loop/node-browser`, write `priority.ts` that schedules a `setTimeout` at `0` ms. Inside that timer's callback, in this order: print `"in timer"`, attach `Promise.resolve().then(() => console.log("promise"))`, and call `process.nextTick(() => console.log("nextTick"))`.

  Because Node drains the nextTick queue before promise microtasks inside a callback, the output must be:

  ```
  in timer
  nextTick
  promise
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/node-browser
hints:
  - 'Put everything inside `setTimeout(() => { ... }, 0)`.'
  - 'Schedule the promise first and the `nextTick` second — order of scheduling does not change the result.'
  - '`process.nextTick` runs before the promise microtask because its queue drains first.'
checks:
  - name: nextTick runs before the promise inside the callback
    run: cd /home/learner/lab/the-event-loop/node-browser && node priority.ts
    expect: |
      in timer
      nextTick
      promise
solution: |
  cd ~/lab/the-event-loop/node-browser
  cat > priority.ts <<'EOF'
  setTimeout(() => {
    console.log("in timer")
    Promise.resolve().then(() => console.log("promise"))
    process.nextTick(() => console.log("nextTick"))
  }, 0)
  EOF
  node priority.ts
```
