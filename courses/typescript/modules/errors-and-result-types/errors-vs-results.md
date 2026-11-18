---
id: errors-vs-results
title: "Errors versus results"
summary: "Throwing and returning a `Result` are two ways to report failure, and the choice depends on whether the failure is expected and recoverable. This lesson sets out the rule, which is to throw for bugs and unrecoverable states and to return a `Result` for failures the caller will branch on. It then shows the two adapters that convert between the styles at a boundary, a `toResult` that wraps a throwing call into a value and an `unwrap` that turns a `Result` back into a throw once you have decided that the failure cannot be handled there."
minutes: 25
objectives:
  - "Decide between throwing and returning a `Result` by the nature of the failure"
  - "Throw for programming bugs and unrecoverable states"
  - "Return a `Result` for expected failures a caller will handle"
  - "Wrap a throwing call into a value with a `toResult` adapter"
  - "Collapse a `Result` into a throw with an `unwrap` adapter"
sources:
  - title: "MDN: Control Flow and Error Handling"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Control_flow_and_error_handling
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "TypeScript Handbook: Everyday Types (Union Types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The narrowing that a returned `Result` relies on. The caller branches on the tag, where a thrown error relies on `try` and `catch` instead."
  - title: "MDN: Promise.prototype.catch()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/catch
    kind: reference
    note: "How a rejected promise, the async form of a thrown error, is handled in async code. It is the counterpart to a caller branching on a returned `Result`."
---

## The rule for choosing

You now have both styles. A thrown `Error` travels up the stack until a `try` and `catch` stops it. A returned `Result` sits in the type signature and makes the caller branch. Neither is always right. One question decides it, which is whether the failure is expected and recoverable:

- Throw when the failure is a bug or an unrecoverable state, such as an impossible argument, a broken invariant or a missing file that the program cannot run without. The caller near the failure usually cannot do anything useful, so let the error unwind to a top-level handler that logs it and exits.
- Return a `Result` when the failure is expected and the immediate caller will act on it, such as an invalid age typed by a user, a lookup that missed or a parse that failed. These are not bugs. They are ordinary outcomes, and a `Result` makes handling them something the compiler checks.

A rough table:

```text
Situation                              Style
-------------------------------------  -----------------
Invalid user input                     Result
A lookup that may miss                 Result or Option
A parse that may fail                  Result
A broken internal invariant            throw
An argument that should be impossible  throw
A resource the program needs to run    throw
```

The test is whether the caller will branch on the failure or only log it. If it will branch, return a `Result`. If it will log and give up, throw. A `Result` that every caller unwraps at once should have been a throw. A thrown error that every caller wraps in `try` and `catch` to recover should have been a `Result`.

```quiz
id: evr-which-style
question: "A function validates a user-submitted form field. An invalid field is a normal, expected outcome the caller shows to the user. Which style fits?"
options:
  - text: "Return a `Result`, because the failure is expected and the caller will branch on it to show a message"
    correct: true
  - "Throw, because every failure should throw"
  - "Return `undefined`, because the caller can check for it without knowing the reason"
  - "Either, because the two styles behave the same"
explain: "Invalid input is an expected outcome that the caller handles, so a `Result` makes the compiler check that handling. Throwing would move a common case onto a path meant for unexpected failures."
```

## `toResult` wraps a throwing call at a boundary

Real code mixes the styles. A library throws, and your code prefers results. The adapter is `toResult`, which runs the throwing call inside a `try` and `catch` and returns its outcome as a value. It belongs at the boundary where the two styles meet.

```console runnable
$ mkdir -p ~/lab/errors-and-result-types/choose

$ cd ~/lab/errors-and-result-types/choose

$ cat > bridge.ts <<'EOF'
type Result<T> =
  | { ok: true; value: T }
  | { ok: false; error: Error }

// A throwing API: good for a programming bug you do not expect to handle.
function requirePositive(n: number): number {
  if (n <= 0) {
    throw new Error("expected a positive number, got " + n)
  }
  return n
}

// Wrap a throwing call so an expected failure becomes a value.
function toResult<T>(fn: () => T): Result<T> {
  try {
    return { ok: true, value: fn() }
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err : new Error(String(err)) }
  }
}

const good = toResult(() => requirePositive(5))
const bad = toResult(() => requirePositive(-2))

console.log(good.ok ? "value " + good.value : "error " + good.error.message)
console.log(bad.ok ? "value " + bad.value : "error " + bad.error.message)
EOF

$ node bridge.ts
value 5
error expected a positive number, got -2
```

`toResult` takes a function, runs it and converts a return into `{ ok: true }` and a throw into `{ ok: false }`. `requirePositive(5)` returns, so the first line prints `value 5`. `requirePositive(-2)` throws, so the second line prints the message. The expression `err instanceof Error ? err : new Error(String(err))` is the narrowing from the-error-type-in-catch lesson. It makes sure the `error` field is always a real `Error`, even if the wrapped code threw a string. Past this boundary, callers branch on `.ok` instead of writing `try` and `catch` everywhere.

## `unwrap` turns a `Result` into a throw

The reverse adapter is `unwrap`. You have a `Result`, and you have decided that a failure cannot be recovered from at this point, so you throw. This is how a `Result` goes back to throwing at the point where no caller can usefully branch any more:

```console runnable
$ cat > unwrap.ts <<'EOF'
type Result<T> =
  | { ok: true; value: T }
  | { ok: false; error: string }

function parsePort(input: string): Result<number> {
  const n = Number(input)
  if (!Number.isInteger(n) || n < 1 || n > 65535) {
    return { ok: false, error: "not a valid port: " + input }
  }
  return { ok: true, value: n }
}

// Expected failure: handled as a value, no throw.
const maybe = parsePort("abc")
console.log(maybe.ok ? "port " + maybe.value : "rejected: " + maybe.error)

// Decided it is unrecoverable here: turn the Result into a throw.
function unwrap<T>(r: Result<T>): T {
  if (!r.ok) {
    throw new Error(r.error)
  }
  return r.value
}

try {
  unwrap(parsePort("70000"))
} catch (err) {
  console.log("threw: " + (err as Error).message)
}

console.log(unwrap(parsePort("8080")))
EOF

$ node unwrap.ts
rejected: not a valid port: abc
threw: not a valid port: 70000
8080
```

`parsePort` returns a `Result`, so a caller that wants to recover branches on it, and the `"abc"` case prints `rejected: not a valid port: abc`. Where a bad port means the program cannot start, `unwrap` turns the failure into a throw, so `"70000"` throws and the `catch` prints `threw: not a valid port: 70000`. Where the value is valid, `unwrap` returns it, so `"8080"` gives `8080`. The two adapters connect the styles, with `toResult` going from throws to results and `unwrap` going back. Choosing a default style for a codebase and converting only at the edges keeps error handling consistent.

```quiz
id: evr-unwrap
question: "What does an `unwrap(result)` helper do with a `{ ok: false }` result?"
options:
  - text: "It throws, because it turns a failure held as a value back into an exception where no caller can recover"
    correct: true
  - "It returns `undefined`, because a failed `Result` has no value"
  - "It returns the error as a value, because `unwrap` removes only the tag"
  - "It retries the operation, because a failed `Result` may succeed the second time"
explain: "`unwrap` is the adapter from `Result` to throw. It returns the value on success and throws on failure. You use it where the failure cannot be recovered from, so an exception that reaches a top-level handler is the right outcome."
```

```mistakes
- **Throwing for every failure.** An expected outcome hidden in an exception is easy to forget and does not appear in the signature. Return a `Result` where the caller will branch.
- **Returning a `Result` everywhere, including for bugs.** A broken invariant that no caller can fix becomes extra code that every caller has to pass along. Throw it and let a top-level handler deal with it.
- **Mixing styles with no boundary.** Half the functions throw and half return, with no `toResult` or `unwrap` between them. Pick a default for each layer and convert only at the edges.
- **Calling `unwrap` on a `Result` in every caller.** If every call site unwraps at once, the failure was never recoverable there, and the function should have thrown in the first place.
```

## Practice

```task
id: evr-to-result
title: Adapt a throwing call into a Result
goal: |
  Work in `~/lab/errors-and-result-types/choose`. Write `adapt.ts` with four parts:

  - A type `Result<T>` with the variants `{ ok: true; value: T }` and `{ ok: false; error: Error }`.
  - A function `positive(n: number): number` that throws `new Error("not positive")` when `n <= 0` and returns `n` otherwise.
  - A function `toResult<T>(fn: () => T): Result<T>` that runs `fn` and converts its outcome.
  - Two `console.log` calls that print the `.ok` of `toResult(() => positive(3))` and then of `toResult(() => positive(-1))`.

  The output of `node adapt.ts` must be exactly:

  ```
  true
  false
  ```

  A second check looks for `function toResult` in `adapt.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/choose
hints:
  - 'In `toResult`, return `{ ok: true, value: fn() }` inside a `try`.'
  - 'In the `catch`, return `{ ok: false, error: ... }`, and narrow with `instanceof Error`.'
  - 'Print `r.ok` for each call.'
checks:
  - name: It reports success and then failure
    run: cd /home/learner/lab/errors-and-result-types/choose && node adapt.ts
    expect: |
      true
      false
  - name: It wraps the call in a toResult adapter
    run: cd /home/learner/lab/errors-and-result-types/choose && grep -qE 'function toResult' adapt.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/choose
  cat > adapt.ts <<'EOF'
  type Result<T> =
    | { ok: true; value: T }
    | { ok: false; error: Error }

  function positive(n: number): number {
    if (n <= 0) {
      throw new Error("not positive")
    }
    return n
  }

  function toResult<T>(fn: () => T): Result<T> {
    try {
      return { ok: true, value: fn() }
    } catch (err) {
      return { ok: false, error: err instanceof Error ? err : new Error(String(err)) }
    }
  }

  console.log(toResult(() => positive(3)).ok)
  console.log(toResult(() => positive(-1)).ok)
  EOF
  node adapt.ts
```

```task
id: evr-unwrap-throw
title: Collapse a Result with unwrap
goal: |
  Work in `~/lab/errors-and-result-types/choose`. Write `collapse.ts` with four parts:

  - A type `Result<T>` with the variants `{ ok: true; value: T }` and `{ ok: false; error: string }`.
  - A function `unwrap<T>(r: Result<T>): T` that returns the value on success and throws `new Error(r.error)` on failure.
  - A `console.log` call that prints `unwrap({ ok: true, value: 42 })`.
  - A `try` block that calls `unwrap({ ok: false, error: "nope" })`, and a `catch` block that prints `caught: ` followed by the message.

  The output of `node collapse.ts` must be exactly:

  ```
  42
  caught: nope
  ```

  A second check looks for `throw new Error` in `collapse.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/choose
hints:
  - 'In `unwrap`, write `if (!r.ok) throw new Error(r.error)` and then `return r.value`.'
  - 'The success call prints `42` directly.'
  - 'Wrap the failing call in `try` and `catch`, and read `(err as Error).message`.'
checks:
  - name: It returns the value and then throws on failure
    run: cd /home/learner/lab/errors-and-result-types/choose && node collapse.ts
    expect: |
      42
      caught: nope
  - name: unwrap throws on the failure variant
    run: cd /home/learner/lab/errors-and-result-types/choose && grep -qE 'throw new Error' collapse.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/choose
  cat > collapse.ts <<'EOF'
  type Result<T> =
    | { ok: true; value: T }
    | { ok: false; error: string }

  function unwrap<T>(r: Result<T>): T {
    if (!r.ok) {
      throw new Error(r.error)
    }
    return r.value
  }

  console.log(unwrap({ ok: true, value: 42 }))
  try {
    unwrap({ ok: false, error: "nope" })
  } catch (err) {
    console.log("caught: " + (err as Error).message)
  }
  EOF
  node collapse.ts
```
