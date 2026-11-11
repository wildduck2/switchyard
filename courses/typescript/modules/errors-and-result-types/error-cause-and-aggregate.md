---
id: error-cause-and-aggregate
title: "Error cause and AggregateError"
summary: "Modern JavaScript gives an error two ways to carry more than a message: the `cause` option chains a high-level error to the low-level one that triggered it, and `AggregateError` bundles many errors into one. This lesson throws a wrapped error with `new Error(msg, { cause })` and reads the chain back, builds an `AggregateError` from a list and iterates its `.errors`, and shows the standard-library source of one — a `Promise.any` where every input rejected."
minutes: 24
objectives:
  - "Chain a high-level error to its trigger with `{ cause }`"
  - "Read `err.cause` back and narrow it"
  - "Collect several errors into one `AggregateError`"
  - "Iterate an `AggregateError`'s `.errors` array"
  - "Recognise the `AggregateError` that `Promise.any` throws"
sources:
  - title: "MDN: Error.prototype.cause"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/cause
  - title: "MDN: AggregateError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AggregateError
  - title: "MDN: Promise.any"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/any
resources:
  - title: "MDN: AggregateError() constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AggregateError/AggregateError
    kind: reference
    note: "The exact constructor signature — an iterable of errors, then an optional message — used to build one by hand."
  - title: "MDN: Promise.allSettled"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/allSettled
    kind: docs
    note: "The other way to collect many outcomes at once, covered in the promises module — it never throws, returning a status per entry instead."
---

## Chaining with cause

When a low-level failure forces a high-level one, you want to report the high-level error without throwing away the detail underneath. The `Error` constructor's second argument — an options object with a `cause` — does exactly that: it links this error to the one that triggered it, so a catcher can read both the summary and the root.

```console runnable
$ mkdir -p ~/lab/errors-and-result-types/cause

$ cd ~/lab/errors-and-result-types/cause

$ cat > cause.ts <<'EOF'
function readConfig(): string {
  try {
    throw new Error("ENOENT: no such file, open 'config.json'")
  } catch (low) {
    throw new Error("could not start: config missing", { cause: low })
  }
}

try {
  readConfig()
} catch (err) {
  if (err instanceof Error) {
    console.log("top:", err.message)
    if (err.cause instanceof Error) {
      console.log("cause:", err.cause.message)
    }
  }
}
EOF

$ node cause.ts
top: could not start: config missing
cause: ENOENT: no such file, open 'config.json'
```

`readConfig` catches the low-level file error and re-throws a domain error that says what it means for the program — "could not start" — while keeping the original as its `cause`. The outer catch prints the summary, then reaches into `err.cause` for the detail. Note that `cause` is typed `unknown` (anything can be a cause, just as anything can be thrown), so you narrow it with `instanceof Error` before reading `.message`. This is the clean alternative to stuffing the original message into a string: the structured link survives, and tools that print errors show the whole chain.

```quiz
id: eca-cause-type
question: "After `catch (err)` with `err` narrowed to `Error`, what is the type of `err.cause`?"
options:
  - text: "`unknown` — a cause can be any value, so you narrow it before use"
    correct: true
  - "`Error` — a cause is always an `Error`"
  - "`string`"
  - "`undefined` whenever no cause was set, and `Error` otherwise"
explain: "`cause` is typed `unknown` because any value may be passed as a cause, exactly like a thrown value. Narrow it with `instanceof Error` (or another guard) before reading its members."
```

## Collecting many with AggregateError

Sometimes a single operation fails in several ways at once — every mirror in a list is down, every validator rejects a form. `AggregateError` is the built-in for that: one error object whose `.errors` property is the array of underlying errors. Build one from a list and a summary message:

```console runnable
$ cat > aggregate.ts <<'EOF'
const err = new AggregateError(
  [new Error("mirror A down"), new Error("mirror B down")],
  "all mirrors failed",
)

console.log(err.message)
console.log(err.errors.length)
for (const e of err.errors) {
  console.log("-", (e as Error).message)
}
EOF

$ node aggregate.ts
all mirrors failed
2
- mirror A down
- mirror B down
```

The constructor takes an iterable of errors first, then the optional summary message. `err.message` is the summary; `err.errors` is the array you iterate to report each failure. It is a normal `Error` subclass, so `err instanceof Error` is `true` and a generic handler still catches it — but a handler that knows to look checks `instanceof AggregateError` and walks `.errors`.

## Where the standard library throws one

You do not only build `AggregateError`s; the runtime hands you one. `Promise.any` resolves with the first input that succeeds — but if *every* input rejects, there is no single error to report, so it rejects with an `AggregateError` holding them all:

```console runnable
$ cat > promiseany.ts <<'EOF'
const a = Promise.reject(new Error("A failed"))
const b = Promise.reject(new Error("B failed"))

Promise.any([a, b]).catch((err) => {
  console.log(err instanceof AggregateError)
  console.log(err.message)
  console.log(err.errors.map((e: Error) => e.message).join(", "))
})
EOF

$ node promiseany.ts
true
All promises were rejected
A failed, B failed
```

Both promises reject, so `Promise.any` gives up and rejects with an `AggregateError`. Its `.message` is the runtime's own `All promises were rejected`, and its `.errors` holds the two underlying failures in input order. This is the shape you handle whenever `Promise.any` can fail — the subject of the [[promises]] module's combinator lesson. (The `.catch` here is used instead of top-level `await`, which this script form does not allow.)

```quiz
id: eca-promise-any
question: "`Promise.any([p1, p2])` where both `p1` and `p2` reject. What does the returned promise do?"
options:
  - text: "Rejects with an `AggregateError` whose `.errors` holds both rejection reasons"
    correct: true
  - "Resolves with `undefined`"
  - "Rejects with the first rejection reason only"
  - "Never settles"
explain: "`Promise.any` wants the first fulfilment. If every input rejects, it rejects with an `AggregateError` collecting all the reasons — the one place the standard library throws one at you."
```

```mistakes
- **Putting the cause in the message string.** `new Error(\"failed: \" + low.message)` loses the structured link and the original stack. Pass `{ cause: low }` and keep both.
- **Reading `err.cause.message` without narrowing.** `cause` is `unknown`. Guard it with `instanceof Error` first, or you get `TS18046`.
- **Assuming `Promise.any` rejects with a single error.** It rejects with an `AggregateError`; the reasons are in `.errors`, not in `.message`.
- **Reaching for `AggregateError` when one error will do.** It is for genuinely multiple failures. A single failure is a plain `Error` with a `cause`.
```

## Practice

```task
id: eca-wrap-cause
title: Wrap a low-level error as a cause
goal: |
  Work in `~/lab/errors-and-result-types/cause`. Write `wrap.ts` with a function `start()` that catches a low-level `new Error("port 80 in use")` and re-throws `new Error("server failed to start", { cause: low })`. Call it, catch the result, and print the top message, then — narrowing `cause` to `Error` — the cause message.

  The output must be exactly:

  ```
  server failed to start
  port 80 in use
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/cause
hints:
  - 'Throw the low-level error inside a `try`, catch it as `low`, then throw the wrapper with `{ cause: low }`.'
  - 'Read `err.cause` only after `if (err.cause instanceof Error)`.'
  - 'Both `err` and `err.cause` need an `instanceof Error` narrow.'
checks:
  - name: It prints the top message then the cause message
    run: cd /home/learner/lab/errors-and-result-types/cause && node wrap.ts
    expect: |
      server failed to start
      port 80 in use
  - name: It passes the low-level error as a cause
    run: cd /home/learner/lab/errors-and-result-types/cause && grep -qE 'cause' wrap.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/cause
  cat > wrap.ts <<'EOF'
  function start(): void {
    try {
      throw new Error("port 80 in use")
    } catch (low) {
      throw new Error("server failed to start", { cause: low })
    }
  }

  try {
    start()
  } catch (err) {
    if (err instanceof Error) {
      console.log(err.message)
      if (err.cause instanceof Error) {
        console.log(err.cause.message)
      }
    }
  }
  EOF
  node wrap.ts
```

```task
id: eca-aggregate-build
title: Bundle validation failures
goal: |
  Still in `~/lab/errors-and-result-types/cause`, write `bundle.ts` that builds an `AggregateError` from two errors — `new Error("name required")` and `new Error("age must be positive")` — with the summary `"validation failed"`. Print the summary, the count of errors, and each error's message prefixed with `- `.

  The output must be exactly:

  ```
  validation failed
  2
  - name required
  - age must be positive
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/cause
hints:
  - 'The constructor is `new AggregateError([...errors], "summary")`.'
  - 'Read `.message` for the summary and `.errors.length` for the count.'
  - 'Loop `for (const e of agg.errors)` and print `"- " + (e as Error).message`.'
checks:
  - name: It prints the summary, count and each message
    run: cd /home/learner/lab/errors-and-result-types/cause && node bundle.ts
    expect: |
      validation failed
      2
      - name required
      - age must be positive
  - name: It builds an AggregateError
    run: cd /home/learner/lab/errors-and-result-types/cause && grep -qE 'new AggregateError' bundle.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/cause
  cat > bundle.ts <<'EOF'
  const agg = new AggregateError(
    [new Error("name required"), new Error("age must be positive")],
    "validation failed",
  )

  console.log(agg.message)
  console.log(agg.errors.length)
  for (const e of agg.errors) {
    console.log("- " + (e as Error).message)
  }
  EOF
  node bundle.ts
```
