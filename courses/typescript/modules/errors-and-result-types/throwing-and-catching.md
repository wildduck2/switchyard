---
id: throwing-and-catching
title: "Throwing and catching"
summary: "A `throw` statement stops the current work and passes a value up the call stack until a `try` and `catch` catches it, and a `finally` block runs on the way out whether the work succeeded or failed. This lesson covers throwing an `Error`, catching it and cleaning up in `finally`, even when a `return` is on its way out. It also shows that JavaScript lets you throw any value, not only an `Error`, which is why the next lesson has to deal with a catch variable that could be anything."
minutes: 24
objectives:
  - "Throw an `Error` and catch it with `try` and `catch`"
  - "Read `.message` from a caught `Error`"
  - "Run cleanup in a `finally` block on both success and failure"
  - "See that `finally` runs even when the `try` returns"
  - "Recognize that any value can be thrown, not only an `Error`"
sources:
  - title: "MDN: try...catch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/try...catch
  - title: "MDN: throw"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
  - title: "MDN: Error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error
resources:
  - title: "MDN: Control Flow and Error Handling"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Control_flow_and_error_handling
    kind: docs
    note: "The JavaScript Guide chapter on block statements, `if` and `switch`, and the exception statements `throw` and `try...catch`, with sections on the `finally` block and on using `Error` objects."
  - title: "MDN: Error.prototype.message"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/message
    kind: reference
    note: "The property you read in almost every catch block, the readable string passed to the `Error` constructor."
---

## Throwing and catching

Most of a program runs from top to bottom, one statement after the next. A `throw` breaks that order. It stops the current function at once and starts unwinding the call stack, passing a value up one function call at a time until something catches it. What catches it is a `try` and `catch` block. You wrap the risky code in `try`, and the `catch` block receives the thrown value and decides what to do.

The value you throw is almost always an `Error`, a built-in object that carries a `message` and a stack trace. Throw one when a function cannot do its job, and catch it where you can recover:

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

Follow the flow. `parseAge("42")` returns `42`, which prints. `parseAge("duck")` cannot parse its input, so it throws, and the `throw` ends both `parseAge` and the `try` block at once, so the second `console.log` never prints. Control jumps to `catch`, which reads the message and prints `caught: not a number: duck`. Then `finally` prints `done`. The `(err as Error)` assertion is there because the type of the catch variable is not `Error` by default. The next lesson, the-error-type-in-catch, explains why and shows a safer way.

## `finally` always runs

The `finally` block is the place for cleanup. It runs on the way out of the `try` and `catch`, however you leave, whether by normal completion, a caught error, an uncaught error that is still unwinding or a `return`. That makes it the place to release what the `try` acquired, such as closing a file, releasing a lock or stopping a timer.

The surprising case is `return`. A `finally` block runs after the `try` has computed its return value but before the function hands it back:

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

The order of the lines shows it. `open` prints, then the `try` reaches `return "result"`, but before the function returns, `finally` runs and prints `close`. Only then does `"result"` go back to the caller and print last. The cleanup happened on the way out, with no `catch` involved. A `try` and `finally` with no `catch` is a common and useful form, which does some work and cleans up afterward whatever happens.

```quiz
id: tc-finally-return
question: "A function has `return x` inside a `try`, and a `finally` block. When does the `finally` run?"
options:
  - text: "After the return value is computed but before the function hands it back, because `finally` runs on every exit from the `try`"
    correct: true
  - "Never, because `return` leaves the function at once"
  - "Before the `try` block starts, because cleanup is prepared first"
  - "Only if the `try` throws, because `finally` handles errors"
explain: "`finally` runs on every exit from the `try`, including a `return`. The return value is evaluated first, then `finally` runs, then the value is returned, which is why cleanup in `finally` always happens."
```

## Any value can be thrown

One JavaScript fact shapes everything about typing errors. `throw` does not require an `Error`. You can throw a string, a number, an object or any other value. It is a bad idea, but the language allows it and some third-party code does it, so you cannot assume that a caught value is an `Error`:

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

The first `catch` receives a plain string, so `typeof e` prints `string` and `console.log(e)` prints the string itself, `just a string`. The second receives a plain object, so `typeof e` prints `object`. Neither is an `Error`, so neither has a reliable `.message` or `.stack`. This is why TypeScript does not assume that the catch variable is an `Error`, a promise it could not keep, and types it as `unknown` under `strict` instead. Throwing something other than an `Error` is the mistake, and the `unknown` type protects you from any code that makes it.

```quiz
id: tc-throw-anything
question: "In JavaScript, what kinds of value can you `throw`?"
options:
  - text: "Any value at all, such as a string, a number, an object or an `Error`, because `throw` accepts any expression"
    correct: true
  - "Only an `Error` or a subclass of `Error`, because the runtime checks the type"
  - "Only objects, because a primitive cannot carry a stack"
  - "Only strings, because the message must be text"
explain: "`throw` accepts any value. Throwing an `Error` is the strong convention because it carries a message and a stack, but the language does not enforce it, which is why a catch variable cannot be assumed to be an `Error`."
```

```mistakes
- **Throwing a string or a plain object.** `throw "boom"` has no stack trace and makes every `catch` guess the shape of the value. Always throw an `Error` or a subclass, as in `throw new Error("boom")`.
- **Expecting a caught value to be an `Error`.** It might be anything. Reading `.message` without checking is the bug that the next lesson fixes.
- **Putting a `return` in `finally`.** A `return` or `throw` inside `finally` replaces whatever the `try` was doing, and an error or a result disappears without a trace. Keep `finally` for cleanup only.
- **Using `try` and `catch` for ordinary control flow.** Exceptions are for unexpected failures. A value that you expect to be missing at times is better modeled as a result, which the result-and-option-types lesson covers.
```

## Practice

```task
id: tc-throw-catch
title: Throw on bad input and catch it
goal: |
  Work in `~/lab/errors-and-result-types/throwing`. Write `div.ts` with two parts:

  - A function `divide(a: number, b: number): number` that throws `new Error("division by zero")` when `b` is `0`, and otherwise returns `a / b`.
  - A `try` block that prints `divide(10, 2)` and then `divide(1, 0)`, and a `catch` block that prints `caught:` followed by the message.

  The output of `node div.ts` must be exactly:

  ```
  5
  caught: division by zero
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/throwing
hints:
  - 'Guard with `if (b === 0) throw new Error("division by zero")`.'
  - 'In the catch, read the message with `(err as Error).message`.'
  - 'Put both calls in the same `try`, so the first prints before the second throws.'
checks:
  - name: It prints the quotient then the caught message
    run: cd /home/learner/lab/errors-and-result-types/throwing && node div.ts
    expect: |
      5
      caught: division by zero
  - name: It throws an Error when the divisor is zero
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
  Work in `~/lab/errors-and-result-types/throwing`. Write `cleanup.ts` with three parts:

  - A function `run(fail: boolean): void` whose `try` block prints `work` and then throws `new Error("boom")` when `fail` is `true`, and whose `finally` block prints `cleanup`.
  - A call `run(false)`.
  - A separate `try` block that calls `run(true)`, and a `catch` block that prints `caught`.

  The output of `node cleanup.ts` must be exactly:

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
  - 'Call `run(false)` directly, and wrap `run(true)` in a `try` and `catch`.'
  - '`cleanup` prints on both the success path and the failure path.'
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
