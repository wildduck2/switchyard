---
id: cancellation-with-abortcontroller
title: "Cancellation with AbortController"
summary: "Once async work is in flight there is no built-in way to stop it — unless it was given an `AbortSignal` to watch. An `AbortController` owns a signal; calling `controller.abort(reason)` flips `signal.aborted` to true and fires the signal's `abort` event, and any operation holding that signal can react by rejecting with the reason. This lesson wires a cancellable delay to a signal, aborts it, reads the default `AbortError` you get from a reasonless abort, and uses `signal.throwIfAborted()` to bail out of work early — the one standard the whole platform (including `fetch` and timers) agrees on."
minutes: 25
objectives:
  - "Create an `AbortController` and read its `signal`"
  - "Make an operation cancellable by listening for the signal's `abort` event"
  - "Abort with a custom reason, and read it from the rejection"
  - "Read the default `AbortError` from a reasonless `abort()`"
  - "Bail out early with `signal.throwIfAborted()`"
sources:
  - title: "MDN: AbortController"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortController
  - title: "MDN: AbortSignal"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal
resources:
  - title: "MDN: AbortSignal abort event"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal/abort_event
    kind: docs
    note: "The event a cancellable operation listens for — the hook used in this lesson's `delay` to reject when the signal fires."
  - title: "MDN: AbortSignal.timeout()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal/timeout_static
    kind: reference
    note: "A ready-made signal that aborts itself after a time — the idiomatic way to put a deadline on any signal-aware operation."
---

## A controller and its signal

An `AbortController` is a small object with two parts: a `signal` you hand to the work you want to control, and an `abort()` method you call to cancel it. The signal is read-only from the work's side — it can look at `signal.aborted` and listen for the `abort` event, but only the controller can trigger it.

To make an operation cancellable, it has to *watch* the signal. Here is a `delay` that resolves after a time, but rejects immediately if its signal aborts first:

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

The 1000ms timer never fires: at 10ms the controller aborts, the `abort` listener clears the timeout and rejects with the reason, and `main`'s `catch` prints it. `signal.aborted` is now `true` forever — a signal is one-shot. Notice the first lines of `delay`: if the signal was *already* aborted when the work started, it rejects at once instead of scheduling anything. A correct cancellable operation checks both the current state and future aborts.

## The default reason is an AbortError

You passed `new Error("timed out")` as the reason above. If you call `abort()` with no argument, the platform fills in a standard reason: a `DOMException` whose `name` is `"AbortError"`. This is the reason `fetch` and other built-ins produce, so handling `AbortError` by name is the portable way to recognise a cancellation:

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

`controller.signal.reason` holds whatever you passed to `abort(...)`, or this default `AbortError` when you passed nothing. Code that cancels for an ordinary reason (a user navigated away, a newer request superseded this one) often treats an `AbortError` as "not really an error" — it catches it, checks `err.name === "AbortError"`, and stays quiet instead of logging a failure.

```quiz
id: ca-abort-default
question: "You call `controller.abort()` with no argument. What is `controller.signal.reason`?"
options:
  - text: "A `DOMException` whose `name` is `\"AbortError\"`"
    correct: true
  - "`undefined` — you passed no reason"
  - "The string `\"aborted\"`"
  - "A `TypeError`"
explain: "A reasonless `abort()` sets the signal's reason to a standard `AbortError` DOMException with the message \"This operation was aborted\". Pass an argument to `abort(reason)` to use your own reason instead."
```

## Bailing out early with throwIfAborted

For synchronous checkpoints inside a longer job, `signal.throwIfAborted()` is the shortcut: it does nothing while the signal is live, and throws the reason once it has aborted. Drop it before each unit of work to stop as soon as cancellation happens:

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

`step("one")` runs because the signal is still live. After `abort`, `step("two")` throws at its `throwIfAborted()` and never reaches its `console.log`. Between the `abort` event for asynchronous work and `throwIfAborted()` for synchronous checkpoints, a signal lets you stop cleanly at whatever granularity your job allows.

The same signal plugs into the platform's own cancellable APIs. `fetch(url, { signal })` aborts an in-flight request, `setTimeout` has a signal-aware cousin, and `AbortSignal.timeout(ms)` hands you a signal that aborts itself after a deadline — so you rarely wire the timer by hand in real code.

```quiz
id: ca-make-cancellable
question: "What must a long-running async operation do to be cancellable with an `AbortSignal`?"
options:
  - text: "Watch the signal — check `signal.aborted`/`throwIfAborted()` and/or listen for the `abort` event — and reject or stop when it fires"
    correct: true
  - "Nothing — `abort()` force-kills any promise automatically"
  - "Return the `AbortController` from the function"
  - "Call `controller.abort()` on itself"
explain: "`abort()` only flips the signal and fires its event; it cannot reach inside arbitrary work. The operation must cooperate by watching the signal and stopping when it aborts. Built-ins like `fetch` already do this when you pass `{ signal }`."
```

```mistakes
- **Thinking `abort()` stops any promise.** It only signals. Work that does not watch the signal keeps running. Make the operation cooperate.
- **Ignoring the already-aborted case.** If the signal aborted before the work began, scheduling a timer and only listening for future `abort` events misses it. Check `signal.aborted` (or `throwIfAborted()`) at the start.
- **Treating an `AbortError` as a real failure.** A deliberate cancellation surfaces as an `AbortError`. Check `err.name === "AbortError"` and handle it as "cancelled", not as a crash.
- **Reusing one controller after it has aborted.** A signal is one-shot — once `aborted` is true it stays true. Create a fresh `AbortController` for each new cancellable operation.
```

## Practice

```task
id: ca-cancellable-delay
title: Abort a delay with a reason
goal: |
  Work in `~/lab/async-await-and-concurrency/cancel`. Write `stop.ts` with a `wait(ms, signal)` that resolves after `ms` but rejects with `signal.reason` if the signal aborts first. In `main`, create a controller, abort it after a short time with `new Error("cancelled")`, await `wait(1000, signal)` in a `try`/`catch`, and print `stopped: cancelled`.

  The output must be exactly:

  ```
  stopped: cancelled
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/cancel
hints:
  - 'In `wait`, call `signal.addEventListener("abort", () => reject(signal.reason))` and `clearTimeout`.'
  - 'Abort with `controller.abort(new Error("cancelled"))` inside a short `setTimeout`.'
  - 'Catch the rejection and print `stopped:` plus the message.'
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
  Still in `~/lab/async-await-and-concurrency/cancel`, write `guard.ts` with a function `run(name, signal)` that calls `signal.throwIfAborted()` and then logs `ran <name>`. Call `run("a", signal)`, then abort the controller with no reason, then call `run("b", signal)` inside a `try`/`catch` that prints the caught reason's `name`.

  The output must be exactly:

  ```
  ran a
  AbortError
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/cancel
hints:
  - 'Call `signal.throwIfAborted()` at the top of `run` before the log.'
  - 'Abort with no argument so the reason is a default `AbortError`.'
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
