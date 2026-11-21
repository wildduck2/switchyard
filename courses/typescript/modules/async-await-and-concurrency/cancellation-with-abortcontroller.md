---
id: cancellation-with-abortcontroller
title: "Cancellation with AbortController"
summary: "Once async work is running, there is no built-in way to stop it, unless it was given an `AbortSignal` to watch. An `AbortController` owns a signal. Calling `controller.abort(reason)` sets `signal.aborted` to `true` and fires the `abort` event of the signal, and any operation that holds that signal can react by rejecting with the reason. This lesson connects a delay to a signal, aborts it, reads the default `AbortError` that an abort with no reason gives and uses `signal.throwIfAborted()` to stop work early. The same signal works with `fetch` and many other APIs that accept one."
minutes: 25
objectives:
  - "Create an `AbortController` and read its `signal`"
  - "Make an operation cancellable by listening for the signal's `abort` event"
  - "Abort with a custom reason and read it from the rejection"
  - "Read the default `AbortError` from an `abort()` call with no reason"
  - "Stop work early with `signal.throwIfAborted()`"
sources:
  - title: "MDN: AbortController"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortController
  - title: "MDN: AbortSignal"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal
resources:
  - title: "MDN: AbortSignal abort Event"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal/abort_event
    kind: docs
    note: "The event that a cancellable operation listens for. The `delay` function in this lesson listens for it to reject when the signal aborts."
  - title: "MDN: AbortSignal.timeout()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal/timeout_static
    kind: reference
    note: "A ready-made signal that aborts itself after a set time. It is the usual way to put a deadline on any operation that accepts a signal."
---

## A controller and its signal

An `AbortController` is a small object with two parts, a `signal` that you pass to the work you want to control and an `abort()` method that you call to cancel it. The work can only read the signal. It can look at `signal.aborted` and listen for the `abort` event, but only the controller can trigger it.

To make an operation cancellable, the operation has to watch the signal. Here is a `delay` that resolves after a set time but rejects at once if its signal aborts first:

```console runnable
$ mkdir -p ~/lab/async-await-and-concurrency/cancel

$ cd ~/lab/async-await-and-concurrency/cancel

$ cat > abort.ts <<'EOF'
function delay(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal.aborted) {
      reject(signal.reason)
      return
    }
    const id = setTimeout(resolve, ms)
    signal.addEventListener("abort", () => {
      clearTimeout(id)
      reject(signal.reason)
    })
  })
}

async function main() {
  const controller = new AbortController()
  // Abort after 10ms, before the 1000ms delay finishes
  setTimeout(() => controller.abort(new Error("timed out")), 10)
  try {
    await delay(1000, controller.signal)
    console.log("delay finished")
  } catch (err) {
    console.log("aborted:", (err as Error).message)
    console.log("signal.aborted:", controller.signal.aborted)
  }
}

main()
EOF

$ node abort.ts
aborted: timed out
signal.aborted: true
```

The 1000 ms timer never fires. At 10 ms the controller aborts, the `abort` listener clears the timeout and rejects with the reason, and the `catch` in `main` prints it. `signal.aborted` is now `true` for good, because a signal can abort only once. Look at the first lines of `delay`. If the signal was already aborted when the work started, the promise rejects at once instead of scheduling anything. A correct cancellable operation checks both the current state and later aborts.

## The default reason is an `AbortError`

You passed `new Error("timed out")` as the reason above. If you call `abort()` with no argument, the platform fills in a standard reason, a `DOMException` whose `name` is `"AbortError"`. `fetch` and other built-ins use the same reason, so checking for `AbortError` by name is the portable way to recognize a cancellation:

```console runnable
$ cat > reason.ts <<'EOF'
const controller = new AbortController()
controller.abort()
console.log("aborted:", controller.signal.aborted)
const reason = controller.signal.reason
console.log("reason name:", reason.name)
console.log("reason message:", reason.message)
EOF

$ node reason.ts
aborted: true
reason name: AbortError
reason message: This operation was aborted
```

`controller.signal.reason` holds whatever you passed to `abort(...)`, or this default `AbortError` when you passed nothing. Its type is `any`, which is why `reason.name` compiles without a check. Code that cancels for an ordinary reason, such as a user leaving the page or a newer request replacing this one, often does not treat an `AbortError` as a failure. It catches the error, checks `err.name === "AbortError"` and stays quiet instead of logging a failure.

```quiz
id: ca-abort-default
question: "You call `controller.abort()` with no argument. What is `controller.signal.reason`?"
options:
  - text: "A `DOMException` whose `name` is `\"AbortError\"`"
    correct: true
  - "`undefined`, because you passed no reason"
  - "The string `\"aborted\"`, because the reason defaults to the state name"
  - "A `TypeError`, because calling `abort()` with no argument is a misuse"
explain: "An `abort()` call with no reason sets the reason of the signal to a standard `DOMException` named `AbortError`, with the message \"This operation was aborted\". Pass an argument to `abort(reason)` to use your own reason instead."
```

## Stopping early with `throwIfAborted`

For synchronous checkpoints inside a longer job, `signal.throwIfAborted()` is the shortcut. It does nothing while the signal is live, and it throws the reason once the signal has aborted. Put it before each unit of work to stop as soon as cancellation happens:

```console runnable
$ cat > throwif.ts <<'EOF'
function step(name: string, signal: AbortSignal): void {
  signal.throwIfAborted()
  console.log("ran", name)
}

const controller = new AbortController()
const signal = controller.signal

step("one", signal)
controller.abort(new Error("stop now"))
try {
  step("two", signal)
} catch (err) {
  console.log("blocked:", (err as Error).message)
}
EOF

$ node throwif.ts
ran one
blocked: stop now
```

`step("one")` runs because the signal is still live. After `abort`, `step("two")` throws at its `throwIfAborted()` and never reaches its `console.log`. With the `abort` event for asynchronous work and `throwIfAborted()` for synchronous checkpoints, a signal lets you stop cleanly at any point that your job allows.

The same signal works with the cancellable APIs of the platform. `fetch(url, { signal })` aborts a request that is still running, the promise version of `setTimeout` in `node:timers/promises` accepts a `signal` option, and `AbortSignal.timeout(ms)` gives you a signal that aborts itself after a deadline. So in real code you rarely wire the timer by hand.

```quiz
id: ca-make-cancellable
question: "What must a long-running async operation do to be cancellable with an `AbortSignal`?"
options:
  - text: "Watch the signal, by checking `signal.aborted` or calling `throwIfAborted()`, or by listening for the `abort` event, and stop when it aborts"
    correct: true
  - "Nothing, because `abort()` stops any promise automatically"
  - "Return the `AbortController` from the function, because the caller needs it to cancel"
  - "Call `controller.abort()` on itself, because only the work knows when to stop"
explain: "`abort()` only changes the signal and fires its event, and it cannot reach inside arbitrary work. The operation must cooperate by watching the signal and stopping when it aborts. Built-ins such as `fetch` already do this when you pass `{ signal }`."
```

```mistakes
- **Thinking `abort()` stops any promise.** It only sends a signal. Work that does not watch the signal keeps running. Make the operation cooperate.
- **Ignoring the case where the signal has already aborted.** If the signal aborted before the work began, scheduling a timer and listening only for later `abort` events misses it. Check `signal.aborted` or call `throwIfAborted()` at the start.
- **Treating an `AbortError` as a real failure.** A deliberate cancellation arrives as an `AbortError`. Check `err.name === "AbortError"` and handle it as a cancellation, not as a crash.
- **Reusing one controller after it has aborted.** A signal aborts only once, so once `aborted` is `true` it stays `true`. Create a new `AbortController` for each new cancellable operation.
```

## Practice

```task
id: ca-cancellable-delay
title: Abort a delay with a reason
goal: |
  Work in `~/lab/async-await-and-concurrency/cancel`. Write `stop.ts` with three parts:

  - A function `wait(ms: number, signal: AbortSignal): Promise<void>` that resolves after `ms` milliseconds but rejects with `signal.reason` if the signal aborts first.
  - An async function `main` that creates a controller, aborts it after a short time with `new Error("cancelled")`, awaits `wait(1000, controller.signal)` in a `try` block and prints `stopped:` followed by the message of the caught error.
  - A call to `main()`.

  A second check looks for `addEventListener` in `stop.ts`. The output of `node stop.ts` must be exactly:

  ```
  stopped: cancelled
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/cancel
hints:
  - 'In `wait`, listen with `signal.addEventListener("abort", ...)`, and in the listener call `clearTimeout` and then `reject(signal.reason)`.'
  - 'Abort with `controller.abort(new Error("cancelled"))` inside a short `setTimeout`.'
  - 'Catch the rejection and print `stopped:` and the message.'
checks:
  - name: It prints the abort reason
    run: cd /home/learner/lab/async-await-and-concurrency/cancel && node stop.ts
    expect: "stopped: cancelled"
  - name: It listens for the abort event
    run: cd /home/learner/lab/async-await-and-concurrency/cancel && grep -q 'addEventListener' stop.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/cancel
  cat > stop.ts <<'EOF'
  function wait(ms: number, signal: AbortSignal): Promise<void> {
    return new Promise((resolve, reject) => {
      if (signal.aborted) return reject(signal.reason)
      const id = setTimeout(resolve, ms)
      signal.addEventListener("abort", () => {
        clearTimeout(id)
        reject(signal.reason)
      })
    })
  }

  async function main() {
    const controller = new AbortController()
    setTimeout(() => controller.abort(new Error("cancelled")), 10)
    try {
      await wait(1000, controller.signal)
      console.log("finished")
    } catch (err) {
      console.log("stopped:", (err as Error).message)
    }
  }

  main()
  EOF
  node stop.ts
```

```task
id: ca-throwifaborted
title: Guard a step with throwIfAborted
goal: |
  Work in `~/lab/async-await-and-concurrency/cancel`. Write `guard.ts` with four parts:

  - A function `run(name: string, signal: AbortSignal): void` that calls `signal.throwIfAborted()` and then prints `ran` followed by `name`.
  - A controller and a call `run("a", controller.signal)`.
  - A call `controller.abort()` with no reason.
  - A call `run("b", controller.signal)` inside a `try` block whose `catch` prints the `name` of the caught reason.

  A second check looks for `throwIfAborted` in `guard.ts`. The output of `node guard.ts` must be exactly:

  ```
  ran a
  AbortError
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/cancel
hints:
  - 'Call `signal.throwIfAborted()` at the top of `run`, before the log.'
  - 'Abort with no argument, so that the reason is a default `AbortError`.'
  - 'In the catch, print `(err as Error).name`.'
checks:
  - name: It runs the first step and blocks the second with an AbortError
    run: cd /home/learner/lab/async-await-and-concurrency/cancel && node guard.ts
    expect: |
      ran a
      AbortError
  - name: It uses throwIfAborted
    run: cd /home/learner/lab/async-await-and-concurrency/cancel && grep -q 'throwIfAborted' guard.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/cancel
  cat > guard.ts <<'EOF'
  function run(name: string, signal: AbortSignal): void {
    signal.throwIfAborted()
    console.log("ran", name)
  }

  const controller = new AbortController()
  const signal = controller.signal

  run("a", signal)
  controller.abort()
  try {
    run("b", signal)
  } catch (err) {
    console.log((err as Error).name)
  }
  EOF
  node guard.ts
```
