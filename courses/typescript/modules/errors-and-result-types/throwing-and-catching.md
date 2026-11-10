---
id: throwing-and-catching
title: "Throwing and catching"
summary: "A `throw` statement aborts the current work and hands a value up the call stack until a `try`/`catch` catches it, and a `finally` block runs on the way out whether the work succeeded or failed. This lesson covers the mechanics — throwing an `Error`, catching it, cleaning up in `finally` even when a `return` or a second throw is in flight — and the JavaScript quirk that you may throw *any* value, not just an `Error`, which is exactly why the next lesson has to deal with a catch variable that could be anything."
minutes: 24
objectives:
  - "Throw an `Error` and catch it with `try`/`catch`"
  - "Read `.message` off a caught `Error`"
  - "Run cleanup in a `finally` block on both success and failure"
  - "See that `finally` runs even when the `try` returns"
  - "Recognise that any value can be thrown, not only an `Error`"
sources:
  - title: "MDN: try...catch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/try...catch
  - title: "MDN: throw"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
  - title: "MDN: Error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
resources:
  - title: "MDN: Control flow and error handling"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Control_flow_and_error_handling
    kind: docs
    note: "The guide that frames throwing and catching as a control-flow tool — where exceptions fit alongside the ordinary statements."
  - title: "MDN: Error.prototype.message"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/message
    kind: reference
    note: "The property you read in almost every catch block — the human-readable string passed to the `Error` constructor."
---

## Throwing and catching

Most of a program runs top to bottom, one statement after the next. A **`throw`** breaks that line: it stops the current function immediately and starts unwinding the call stack, handing a value upward, frame by frame, until something catches it. The thing that catches is a **`try`/`catch`** block — you wrap the risky code in `try`, and the `catch` block receives the thrown value and decides what to do.

The value you throw is almost always an `Error`: a built-in object that carries a `message` and a stack trace. Throw one when a function cannot do its job, catch it where you can recover:

```console runnable
$ mkdir -p ~/lab/errors-and-result-types/throwing

$ cd ~/lab/errors-and-result-types/throwing

$ cat > catch1.ts <<'EOF'
function parseAge(input: string): number {
  const n = Number(input)
  if (Number.isNaN(n)) {
    throw new Error("not a number: " + input)
  }
  return n
}

try {
  console.log(parseAge("42"))
  console.log(parseAge("duck"))
} catch (err) {
  console.log("caught:", (err as Error).message)
} finally {
  console.log("done")
}
EOF

$ node catch1.ts
42
caught: not a number: duck
done
```

Follow the flow. `parseAge("42")` returns `42`, which prints. `parseAge("duck")` cannot parse, so it throws — and the `throw` ends `parseAge` *and* the `try` block at once, so the second `console.log` never runs. Control jumps to `catch`, which reads `err.message` and prints `caught: not a number: duck`. Then `finally` prints `done`. The `(err as Error)` assertion is there because the catch variable's type is not `Error` by default — that is the whole of the next lesson; take it on faith for one more example.

## finally always runs

The `finally` block is the cleanup slot. Its promise is simple and strong: it runs on the way out of the `try`/`catch` no matter *how* you leave — normal completion, a caught error, an uncaught error still unwinding, even a `return`. That makes it the place to release what the `try` acquired: close a file, release a lock, stop a timer.

The surprising case is `return`. A `finally` runs *after* the `try` has computed its return value but *before* the function actually hands it back:

```console runnable
$ cat > finally1.ts <<'EOF'
function openThenClose(): string {
  try {
    console.log("open")
    return "result"
  } finally {
    console.log("close")
  }
}

console.log(openThenClose())
EOF

$ node finally1.ts
open
close
result
```

The order is the proof: `open` prints, then the `try` hits `return "result"` — but before the function returns, `finally` runs and prints `close`. Only then does `"result"` travel back to the caller and print last. The cleanup happened on the way out, with no `catch` involved at all. A `try`/`finally` with no `catch` is a common and useful shape: "do this, and whatever happens, clean up after."

```quiz
id: tc-finally-return
question: "A function has `return x` inside a `try`, and a `finally` block. When does the `finally` run?"
options:
  - text: "After the return value is computed but before the function hands it back to the caller"
    correct: true
  - "It is skipped, because `return` exits immediately"
  - "Before the `try` block starts"
  - "Only if the `try` throws"
explain: "`finally` runs on every exit from the `try`, including a `return`. The return value is evaluated first, then `finally` runs, then the value is returned — which is why cleanup in `finally` always happens."
```

## Any value can be thrown

Here is the JavaScript fact that shapes everything about typing errors: `throw` does not require an `Error`. You can throw a string, a number, an object — any value at all. It is a bad idea, but the language allows it, and third-party code does it, so you cannot assume a caught value is an `Error`:

```console runnable
$ cat > throwvalue.ts <<'EOF'
try {
  throw "just a string"
} catch (e) {
  console.log(typeof e)
  console.log(e)
}

try {
  throw { code: 404, message: "missing" }
} catch (e) {
  console.log(typeof e)
}
EOF

$ node throwvalue.ts
string
just a string
object
```

The first `catch` receives a plain `string`; `typeof e` is `"string"`. The second receives a bare object; `typeof e` is `"object"`. Neither is an `Error`, so neither has a reliable `.message`, a `.stack`, or anything else. This is why TypeScript refuses to assume the catch variable is an `Error` — a promise it could not keep — and types it as `unknown` instead. Throwing a non-`Error` is the mistake; typing the catch as `unknown` is TypeScript protecting you from everyone who makes it.

```quiz
id: tc-throw-anything
question: "In JavaScript, what kinds of value can you `throw`?"
options:
  - text: "Any value at all — a string, number, object, or an `Error`"
    correct: true
  - "Only an `Error` or a subclass of `Error`"
  - "Only objects"
  - "Only strings"
explain: "`throw` accepts any value. Throwing an `Error` is the strong convention because it carries a message and a stack, but the language does not enforce it — which is exactly why a catch variable cannot be assumed to be an `Error`."
```

```mistakes
- **Throwing a string or raw object.** `throw "boom"` loses the stack trace and forces every catcher to guess the shape. Throw `new Error("boom")` — always an `Error` or a subclass.
- **Expecting a caught value to be an `Error`.** It might be anything. Reading `.message` without checking is the bug the next lesson fixes.
- **Putting a `return` in `finally`.** A `return` or `throw` inside `finally` overrides whatever the `try` was doing, silently swallowing an error or a result. Keep `finally` to cleanup only.
- **Using `try`/`catch` for ordinary control flow.** Exceptions are for the exceptional. A value you expect to be absent is better modelled as a result, covered later in this module.
```

## Practice

```task
id: tc-throw-catch
title: Throw on bad input and catch it
goal: |
  Work in `~/lab/errors-and-result-types/throwing`. Write `div.ts` with a function `divide(a: number, b: number): number` that throws `new Error("division by zero")` when `b` is `0`, and otherwise returns `a / b`. Call it once with `10, 2` and once with `1, 0`, wrapping both calls in a `try`/`catch` that prints the result or `caught: ` followed by the message.

  The output must be exactly:

  ```
  5
  caught: division by zero
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/throwing
hints:
  - 'Guard with `if (b === 0) throw new Error("division by zero")`.'
  - 'In the catch, read the message with `(err as Error).message`.'
  - 'Put both calls in the same `try` so the first prints before the second throws.'
checks:
  - name: It prints the quotient then the caught message
    run: cd /home/learner/lab/errors-and-result-types/throwing && node div.ts
    expect: |
      5
      caught: division by zero
  - name: It throws an Error for the zero divisor
    run: cd /home/learner/lab/errors-and-result-types/throwing && grep -qE 'throw new Error' div.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/throwing
  cat > div.ts <<'EOF'
  function divide(a: number, b: number): number {
    if (b === 0) {
      throw new Error("division by zero")
    }
    return a / b
  }

  try {
    console.log(divide(10, 2))
    console.log(divide(1, 0))
  } catch (err) {
    console.log("caught:", (err as Error).message)
  }
  EOF
  node div.ts
```

```task
id: tc-finally-cleanup
title: Prove finally runs on both paths
goal: |
  Still in `~/lab/errors-and-result-types/throwing`, write `cleanup.ts` with a function `run(fail: boolean): void` that in a `try` prints `work`, then throws `new Error("boom")` when `fail` is true, and in a `finally` prints `cleanup`. Call `run(false)` then, in a separate `try`/`catch`, `run(true)` and print `caught` in the catch.

  The output must be exactly:

  ```
  work
  cleanup
  work
  cleanup
  caught
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/throwing
hints:
  - 'The `finally` block prints `cleanup` and belongs inside `run`.'
  - 'Call `run(false)` directly; wrap `run(true)` in a `try`/`catch`.'
  - 'Note `cleanup` prints on both the success and the failure path.'
checks:
  - name: finally runs on both the success and failure paths
    run: cd /home/learner/lab/errors-and-result-types/throwing && node cleanup.ts
    expect: |
      work
      cleanup
      work
      cleanup
      caught
solution: |
  cd ~/lab/errors-and-result-types/throwing
  cat > cleanup.ts <<'EOF'
  function run(fail: boolean): void {
    try {
      console.log("work")
      if (fail) {
        throw new Error("boom")
      }
    } finally {
      console.log("cleanup")
    }
  }

  run(false)
  try {
    run(true)
  } catch {
    console.log("caught")
  }
  EOF
  node cleanup.ts
```
