---
id: node-vs-browser-loops
title: "Node versus browser loops"
summary: "The rule of synchronous code, then microtasks, then one task is the same in the browser and in Node. Node adds two tools that the browser does not have: `process.nextTick`, which runs even before promise callbacks, and `setImmediate`, a task tied to the phases of the Node event loop. This lesson checks which scheduling globals exist in Node and shows `process.nextTick` running before a promise callback inside a normal callback. It then shows the one surprising case, where the top-level code of an ES module runs promise callbacks before `process.nextTick`."
minutes: 26
objectives:
  - "List the scheduling globals that Node has and the browser does not, which are `process.nextTick` and `setImmediate`"
  - "Order `process.nextTick` ahead of promise microtasks inside a callback"
  - "Know that `setImmediate` is a Node task with no browser equivalent"
  - "Recognize that a top-level `process.nextTick` in an ES module runs after promise callbacks"
sources:
  - title: "Node.js Learn: The Node.js Event Loop"
    url: https://nodejs.org/en/learn/asynchronous-work/event-loop-timers-and-nexttick
  - title: "Node.js Learn: Understanding process.nextTick()"
    url: https://nodejs.org/en/learn/asynchronous-work/understanding-processnexttick
  - title: "MDN: Window queueMicrotask() Method"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/queueMicrotask
resources:
  - title: "Node.js: Timers (setImmediate)"
    url: https://nodejs.org/api/timers.html#setimmediatecallback-args
    kind: reference
    note: "The reference for `setImmediate`, which runs its callback after the callbacks of I/O events. The browser has no such function."
  - title: "Node.js: Process (When to Use queueMicrotask() vs. process.nextTick())"
    url: https://nodejs.org/api/process.html#when-to-use-queuemicrotask-vs-processnexttick
    kind: docs
    note: "The Node docs on the two queues. They show that `process.nextTick` runs first in CommonJS and last at the top level of an ES module, which is the surprise at the end of this lesson."
---

## Same core, different extras

The event loop from the earlier lessons runs all synchronous code, then empties the microtask queue, then takes one task. Both the browser and Node follow that model. Promise callbacks are microtasks in both, and timers are tasks in both. Code written to that rule runs in the same order wherever it runs, and that covers most of what you need.

Node adds two scheduling functions that the browser has no equivalent for. Check which globals exist. This is Node, so they are all present:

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

In a browser, `typeof process` is `"undefined"` and so is `typeof setImmediate`. Only `queueMicrotask`, `setTimeout` and promises exist in both. `process.nextTick` and `setImmediate` exist only in Node, and they sit at opposite ends of a turn. `nextTick` runs before promise microtasks, and `setImmediate` runs as a task.

> The TypeScript compiler knows that `process` and `setImmediate` exist only when the `@types/node` definitions are installed. Without them, `tsc` reports `error TS2591: Cannot find name 'process'`. The code still runs under `node`, which strips the types, but checking code that uses Node globals needs those definitions. That is a reminder that these globals come from Node and are not part of the language.

## `process.nextTick` runs before promises

Node keeps a separate queue for `process.nextTick` callbacks. Every time Node empties that queue, it empties the promise microtask queue right after it. So inside a normal callback, such as a timer or an I/O handler, a `nextTick` callback runs ahead of a promise callback scheduled right next to it:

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

Inside the timer callback, `nextTick` was scheduled after the promise, yet it ran first. Node empties the `nextTick` queue before the promise microtask queue, so `nextTick` has the highest priority of all. That is why the Node docs warn against overusing it. A `nextTick` callback that schedules itself again starves promises, timers and I/O. Use it rarely, because a promise microtask or `queueMicrotask` works in every runtime.

```quiz
id: nb-nexttick
question: "Inside a timer callback, a promise `.then` and a `process.nextTick` are scheduled in that order. Which runs first, and why?"
options:
  - text: "`process.nextTick`, because Node empties its `nextTick` queue before the promise microtask queue"
    correct: true
  - "The promise, because it was scheduled first and microtasks run first in, first out"
  - "Both at once, because Node runs them in parallel on its thread pool"
  - "Neither, because a `setImmediate` callback must run before both"
explain: "Node processes the `process.nextTick` queue ahead of the promise microtask queue, so `nextTick` runs first whatever the order of scheduling. It exists only in Node and has the highest priority of all."
```

## The one surprise is top-level `nextTick` in an ES module

At the top level of a file, the order of `nextTick` and promises depends on how Node loads the file. The `package.json` in `~/lab` has no `type` field, so a `.ts` file with no `import` or `export` runs as CommonJS. In CommonJS, top-level code follows the same priority as a callback:

```console runnable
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
nextTick
promise
queueMicrotask
timeout
```

After the two synchronous lines, `nextTick` runs first, then the two microtasks in the order they were queued, and then the timer. A `.mts` file always runs as an ES module. Copy the same code into one and run it:

```console runnable
$ cp toplevel.ts toplevel.mts

$ node toplevel.mts
start
end
promise
queueMicrotask
nextTick
timeout
```

The code is the same, but now `promise` and `queueMicrotask` run before `nextTick`. Node evaluates an ES module as part of the microtask queue, so when the top-level code finishes, Node is already in the middle of emptying that queue. The two microtasks run there, and the `nextTick` queue gets its turn only afterward. Inside any ordinary callback, such as the timer in the earlier example, the usual Node priority returns and `nextTick` leads again. The `timeout` task is last in both runs. So do not depend on the order of `nextTick` and promises at the top level of a file, because it depends on the module system. The facts that never change are synchronous code first, microtasks before tasks and timers last.

```quiz
id: nb-portable
question: "Which ordering fact holds in both the browser and Node, both inside callbacks and at the top level?"
options:
  - text: "Synchronous code runs first, then promise microtasks, then timer tasks, because every runtime follows that event loop model"
    correct: true
  - "`process.nextTick` always runs before every promise callback, because its queue has the highest priority"
  - "`setImmediate` always runs before `setTimeout`, because immediate means no delay"
  - "Top-level `nextTick` always runs before top-level promise callbacks, because top-level code is like a callback"
explain: "The order of synchronous code, then microtasks, then tasks holds everywhere. `process.nextTick` and `setImmediate` exist only in Node, and the order of `nextTick` and promises at the top level even depends on the module system, so none of those are facts to rely on across runtimes."
```

```mistakes
- **Assuming `process` and `setImmediate` exist everywhere.** They exist only in Node. In a browser `process` is `undefined`, so use `queueMicrotask` and `setTimeout`, which both runtimes have.
- **Relying on `process.nextTick` to run before promise callbacks at the top level.** At the top level of an ES module it runs after them. The usual Node priority holds inside callbacks and in CommonJS, not during the evaluation of an ES module.
- **Overusing `process.nextTick`.** It has the highest priority, and a `nextTick` callback that schedules itself again starves promises, timers and I/O. Prefer a promise microtask unless you need a callback to run before the promise callbacks.
- **Expecting `tsc` to know `process` without `@types/node`.** Node globals need those type definitions, and without them `tsc` reports `TS2591`, even though the code runs under `node`.
```

## Practice

```task
id: nb-globals
title: Probe the Node-only globals
goal: |
  Work in `~/lab/the-event-loop/node-browser`. Write `probe.ts` with four `console.log` lines that print only the `typeof` of each global, in this order:

  - `process`
  - `setImmediate`
  - `queueMicrotask`
  - `setTimeout`

  All four exist in Node, so the output of `node probe.ts` must be exactly:

  ```
  object
  function
  function
  function
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/node-browser
hints:
  - 'Print `typeof process` first. It is an object, not a function.'
  - 'The other three, `setImmediate`, `queueMicrotask` and `setTimeout`, are each `"function"` in Node.'
  - 'Write each line like `console.log(typeof process)`, with one global per line.'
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
  Work in `~/lab/the-event-loop/node-browser`. Write `priority.ts` with one `setTimeout` with a delay of `0`. Its callback has three statements, in this order:

  - A `console.log` that prints `in timer`.
  - `Promise.resolve().then(() => console.log("promise"))`.
  - `process.nextTick(() => console.log("nextTick"))`.

  Inside a callback, Node empties the `nextTick` queue before the promise microtasks, so the output of `node priority.ts` must be exactly:

  ```
  in timer
  nextTick
  promise
  ```
setup: |
  mkdir -p /home/learner/lab/the-event-loop/node-browser
hints:
  - 'Put everything inside `setTimeout(() => { ... }, 0)`.'
  - 'Schedule the promise first and the `nextTick` second. The order of scheduling does not change the result.'
  - '`process.nextTick` runs before the promise microtask because its queue is emptied first.'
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
