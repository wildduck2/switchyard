---
id: errors-vs-results
title: "Errors versus results"
summary: "Throwing and returning a `Result` are two ways to report failure, and the choice is about whether the failure is expected and recoverable. This lesson sets out the rule — throw for bugs and unrecoverable states, return a `Result` for failures the caller will branch on — and shows the two adapters that convert between the styles at a boundary: a `toResult` that wraps a throwing call into a value, and an `unwrap` that turns a `Result` back into a throw once you have decided the failure cannot be handled here."
minutes: 25
objectives:
  - "Decide between throwing and returning a `Result` by the nature of the failure"
  - "Throw for programming bugs and unrecoverable states"
  - "Return a `Result` for expected failures a caller will handle"
  - "Wrap a throwing call into a value with a `toResult` adapter"
  - "Collapse a `Result` into a throw with an `unwrap` adapter"
sources:
  - title: "MDN: Control flow and error handling"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Control_flow_and_error_handling
  - title: "TypeScript Handbook: More on functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "TypeScript Handbook: Union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The narrowing that a returned `Result` relies on — the caller branches on the tag, where a thrown error relies on `try`/`catch` instead."
  - title: "MDN: Promise.prototype.catch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/catch
    kind: reference
    note: "How a thrown (rejected) failure is handled in async code — the counterpart to a caller branching on a returned `Result`, revisited in the async modules."
---

## The rule: expected, recoverable failure returns

You now have both styles. A thrown `Error` travels up the stack until a `try`/`catch` stops it; a returned `Result` sits in the type signature and forces the caller to branch. Neither is always right. The deciding question is simple:

- **Throw** when the failure is a *bug* or an *unrecoverable state* — an impossible argument, a broken invariant, a missing file the program cannot run without. The caller near the failure usually cannot do anything useful; let it unwind to a top-level handler that logs and exits.
- **Return a `Result`** when the failure is *expected* and the immediate caller will *act* on it — a user typed an invalid age, a lookup missed, a parse failed. These are not bugs; they are ordinary outcomes, and a `Result` makes handling them a compile-time obligation.

A rough table:

```text
Situation                              Style
-------------------------------------  -----------------
Invalid user input                     Result
A lookup that may miss                 Result / Option
A parse that may fail                  Result
A broken internal invariant            throw
An argument that should be impossible  throw
A resource the program needs to run    throw
```

The test is "will the caller branch on this, or just log it?" Branch → return. Log and give up → throw. A `Result` that every caller immediately `unwrap`s should have been a throw; a thrown error that every caller wraps in `try`/`catch` to recover should have been a `Result`.

```quiz
id: evr-which-style
question: "A function validates a user-submitted form field. An invalid field is a normal, expected outcome the caller shows to the user. Which style fits?"
options:
  - text: "Return a `Result` — the failure is expected and the caller will branch on it to show a message"
    correct: true
  - "Throw — all failures should throw"
  - "Return `undefined` and let the caller guess"
  - "Either; there is no meaningful difference"
explain: "Invalid input is an expected outcome the caller handles, so a `Result` makes that handling a checked obligation. Throwing would hide the common case in an exception path meant for the exceptional."
```

## toResult: wrap a throwing call at a boundary

Real code mixes the styles. A library throws; your code prefers results. The adapter is `toResult`: run the throwing call inside a `try`/`catch` and return its outcome as a value. It belongs at the boundary where the two worlds meet.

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

`toResult` takes a function, runs it, and converts a return into `{ ok: true }` and a throw into `{ ok: false }`. The `err instanceof Error ? err : new Error(String(err))` line is the narrowing from earlier in this module, guaranteeing the `error` field is always a real `Error` even if the wrapped code threw a string. Past this boundary, callers branch on `.ok` instead of writing `try`/`catch` everywhere.

## unwrap: collapse a Result into a throw

The reverse adapter is `unwrap`: you have a `Result`, you have decided that *here* a failure is unrecoverable, so you throw. This is how a `Result` re-enters the throwing world at the point where no caller can sensibly branch any more:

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

`parsePort` returns a `Result`, so a caller that wants to recover branches on it (the `"abc"` case prints `rejected: ...`). But where a bad port means the program cannot start, `unwrap` turns the failure into a throw (`"70000"` throws), and where the value is valid it simply returns it (`"8080"` yields `8080`). The two adapters are the seam between the styles: `toResult` going in, `unwrap` coming out. Choosing a default style for a codebase and converting only at the edges keeps error handling consistent.

```quiz
id: evr-unwrap
question: "What does an `unwrap(result)` helper do with a `{ ok: false }` result?"
options:
  - text: "Throws — it converts a handled-as-value failure back into an exception for when no caller can recover"
    correct: true
  - "Returns `undefined`"
  - "Returns the error as a value"
  - "Retries the operation"
explain: "`unwrap` is the Result-to-throw adapter: it returns the value on success and throws on failure. You reach for it at a point where the failure is unrecoverable, so an exception to a top-level handler is the right outcome."
```

```mistakes
- **Throwing for every failure.** Expected outcomes buried in exceptions are easy to forget and invisible in the signature. Return a `Result` where the caller will branch.
- **Returning a `Result` everywhere, including for bugs.** A broken invariant that no caller can fix becomes noise every caller must thread through. Throw it and let a top-level handler deal with it.
- **Mixing styles with no boundary.** Half the functions throw and half return, with no `toResult`/`unwrap` seam. Pick a default per layer and convert only at the edges.
- **`unwrap`ping a `Result` in every caller.** If every call site immediately unwraps, the failure was never recoverable there — it should have thrown in the first place.
```

## Practice

```task
id: evr-to-result
title: Adapt a throwing call into a Result
goal: |
  Work in `~/lab/errors-and-result-types/choose`. Write `adapt.ts` with a throwing `function positive(n: number): number` (throws `new Error("not positive")` when `n <= 0`), a `Result<T>` type (`{ ok: true; value: T } | { ok: false; error: Error }`), and a `toResult<T>(fn: () => T): Result<T>` that runs `fn` and converts its outcome. Print the `.ok` of `toResult(() => positive(3))` and of `toResult(() => positive(-1))`.

  The output must be exactly:

  ```
  true
  false
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/choose
hints:
  - 'In `toResult`, wrap `fn()` in a `try` returning `{ ok: true, value: fn() }`.'
  - 'In the `catch`, return `{ ok: false, error: ... }`, narrowing with `instanceof Error`.'
  - 'Print `r.ok` for each call.'
checks:
  - name: It reports success then failure
    run: cd /home/learner/lab/errors-and-result-types/choose && node adapt.ts
    expect: |
      true
      false
  - name: It wraps the call in a try/catch adapter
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
  Still in `~/lab/errors-and-result-types/choose`, write `collapse.ts` with a `Result<T>` type (`{ ok: true; value: T } | { ok: false; error: string }`) and an `unwrap<T>(r: Result<T>): T` that returns the value on success and throws `new Error(r.error)` on failure. Call `unwrap({ ok: true, value: 42 })` and print it, then `unwrap({ ok: false, error: "nope" })` inside a `try`/`catch` and print `caught: ` + the message.

  The output must be exactly:

  ```
  42
  caught: nope
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/choose
hints:
  - 'In `unwrap`, `if (!r.ok) throw new Error(r.error)` then `return r.value`.'
  - 'The success call prints `42` directly.'
  - 'Wrap the failing call in `try`/`catch` and read `(err as Error).message`.'
checks:
  - name: It returns the value then throws on failure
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
