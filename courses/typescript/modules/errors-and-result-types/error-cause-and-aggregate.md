---
id: error-cause-and-aggregate
title: "Error cause and AggregateError"
summary: "Modern JavaScript gives an error two ways to carry more than a message. The `cause` option links a high-level error to the low-level one that triggered it, and `AggregateError` bundles many errors into one. This lesson throws a wrapped error with `new Error(msg, { cause })` and reads the chain back, builds an `AggregateError` from a list and iterates over its `.errors`. It ends with the place where the standard library creates one, a `Promise.any` call where every input rejected."
minutes: 24
objectives:
  - "Chain a high-level error to its trigger with `{ cause }`"
  - "Read `err.cause` back and narrow it"
  - "Collect several errors into one `AggregateError`"
  - "Iterate over the `.errors` array of an `AggregateError`"
  - "Recognize the `AggregateError` that `Promise.any` rejects with"
sources:
  - title: "MDN: Error.prototype.cause"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/cause
  - title: "MDN: AggregateError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AggregateError
  - title: "MDN: Promise.any"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/any
resources:
  - title: "MDN: AggregateError() Constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AggregateError/AggregateError
    kind: reference
    note: "The arguments for building one by hand, an iterable of errors, an optional message and an optional options object with a `cause`."
  - title: "MDN: Promise.allSettled()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/allSettled
    kind: docs
    note: "Another way to collect many outcomes at once. It never rejects, and it fulfills with an array that holds one status object for each input."
---

## Linking errors with `cause`

When a low-level failure causes a high-level one, you want to report the high-level error without losing the detail underneath. The second argument of the `Error` constructor, an options object with a `cause`, does that. It links the new error to the one that triggered it, so the `catch` block can read both the summary and the original failure.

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

`readConfig` catches the low-level file error and throws a new error that says what the failure means for the program, `could not start`, while keeping the original as its `cause`. The outer catch prints the summary and then reads `err.cause` for the detail. `cause` is typed `unknown`, because any value can be a cause, as any value can be thrown, so you narrow it with `instanceof Error` before reading `.message`. This is better than copying the original message into a string, because the structured link survives with its own stack. Node's `console.log` and its crash report print the whole chain, with the cause on a line that starts with `[cause]:`.

```quiz
id: eca-cause-type
question: "After `catch (err)` with `err` narrowed to `Error`, what is the type of `err.cause`?"
options:
  - text: "`unknown`, because a cause can be any value, so you narrow it before use"
    correct: true
  - "`Error`, because a cause is always an `Error`"
  - "`string`, because the cause holds the original message"
  - "`Error | undefined`, because the compiler tracks whether a cause was set"
explain: "`cause` is typed `unknown` because any value may be passed as a cause, like a thrown value. Narrow it with `instanceof Error` or another check before reading its members."
```

## Collecting many errors with `AggregateError`

Sometimes a single operation fails in several ways at once, such as when every mirror in a list is down or several validators reject a form. `AggregateError` is the built-in class for that. It is one error object whose `.errors` property is the array of underlying errors. Build one from a list and a summary message:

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

The constructor takes an iterable of errors first and then the optional summary message. `err.message` is the summary, `all mirrors failed`, and `err.errors.length` is `2`. `err.errors` is the array you loop over to report each failure, and its type is `any[]`, so the `as Error` assertion only tells the compiler what the elements are. `AggregateError` is a normal `Error` subclass, so `err instanceof Error` is `true` and a general handler still catches it. A handler that expects several failures checks `instanceof AggregateError` and loops over `.errors`.

## Where the standard library throws one

You do not only build an `AggregateError` yourself. The runtime can also give you one. `Promise.any` fulfills with the first input that succeeds, but if every input rejects, there is no single error to report, so it rejects with an `AggregateError` that holds them all:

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

Both promises reject, so `Promise.any` rejects with an `AggregateError`. `true` confirms the class. Its `.message` is the runtime's own text, `All promises were rejected`, and its `.errors` holds the two underlying failures in input order. You handle this shape whenever `Promise.any` can fail, and [[promises]] covers the combinators in full. The example uses `.catch` instead of `await`. `node` would run a top-level `await` here, but `tsc` reports `TS1375` for one in a file with no `import` or `export`.

```quiz
id: eca-promise-any
question: "`Promise.any([p1, p2])` where both `p1` and `p2` reject. What does the returned promise do?"
options:
  - text: "It rejects with an `AggregateError` whose `.errors` holds both rejection reasons, because no input fulfilled"
    correct: true
  - "It fulfills with `undefined`, because there was no value to return"
  - "It rejects with the first rejection reason only, because the first failure ends the race"
  - "It never settles, because it waits for one input to fulfill"
explain: "`Promise.any` waits for the first fulfillment. If every input rejects, it rejects with an `AggregateError` that collects all the reasons. That is the one place in the JavaScript standard library that creates one for you."
```

```mistakes
- **Putting the cause in the message string.** `new Error("failed: " + low.message)` loses the structured link and the original stack. Pass `{ cause: low }` and keep both.
- **Reading `err.cause.message` without narrowing.** `cause` is `unknown`, so the read is `TS18046`. Check it with `instanceof Error` first.
- **Assuming `Promise.any` rejects with a single error.** It rejects with an `AggregateError`, and the reasons are in `.errors`, not in `.message`.
- **Using `AggregateError` when one error is enough.** It is for several real failures. A single failure is a plain `Error`, with a `cause` if another error triggered it.
```

## Practice

```task
id: eca-wrap-cause
title: Wrap a low-level error as a cause
goal: |
  Work in `~/lab/errors-and-result-types/cause`. Write `wrap.ts` with two parts:

  - A function `start(): void` that throws `new Error("port 80 in use")` in a `try`, catches it as `low` and throws `new Error("server failed to start", { cause: low })`.
  - A `try` block that calls `start()`, and a `catch` block that prints the top message and then, after narrowing `err.cause` to `Error`, the message of the cause.

  The output of `node wrap.ts` must be exactly:

  ```
  server failed to start
  port 80 in use
  ```

  A second check looks for `cause` in `wrap.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/cause
hints:
  - 'Throw the low-level error inside a `try`, catch it as `low` and then throw the wrapper with `{ cause: low }`.'
  - 'Read `err.cause.message` only inside `if (err.cause instanceof Error)`.'
  - 'Both `err` and `err.cause` need an `instanceof Error` check.'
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
  Work in `~/lab/errors-and-result-types/cause`. Write `bundle.ts` with two parts:

  - An `AggregateError` built from `new Error("name required")` and `new Error("age must be positive")`, with the summary `"validation failed"`.
  - Code that prints the summary, the number of errors and the message of each error after `- `.

  The output of `node bundle.ts` must be exactly:

  ```
  validation failed
  2
  - name required
  - age must be positive
  ```

  A second check looks for `new AggregateError` in `bundle.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/cause
hints:
  - 'The constructor is `new AggregateError([...errors], "summary")`.'
  - 'Read `.message` for the summary and `.errors.length` for the count.'
  - 'Loop `for (const e of agg.errors)` and print `"- " + (e as Error).message`.'
checks:
  - name: It prints the summary, the count and each message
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
