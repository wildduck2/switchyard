---
id: ordering-and-errors
title: "Ordering and errors"
summary: "The point of `using` is that cleanup is guaranteed, which means it has to run even when the block it protects throws — and then the hard question is what happens when the cleanup itself throws, or when the body and a disposer both throw. The language answers with `SuppressedError`: a single error that carries the newest failure in `.error` and the one it displaced in `.suppressed`, so nothing is silently swallowed and nothing is lost in a chain of failing disposers. This lesson watches disposal fire during a throw, reads a `SuppressedError` field by field, and sees several failing disposers nest into one."
minutes: 26
objectives:
  - "Confirm a disposer runs even when its block throws"
  - "Read a `SuppressedError`: `.error` (the newest failure) and `.suppressed` (what it displaced)"
  - "See a body error and a disposal error combine rather than one hiding the other"
  - "Trace how several failing disposers chain into nested `SuppressedError`s"
sources:
  - title: "TypeScript 5.2 release notes: SuppressedError"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: SuppressedError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SuppressedError
  - title: "MDN: using — error handling"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/using
resources:
  - title: "TC39: Explicit Resource Management — SuppressedError"
    url: https://github.com/tc39/proposal-explicit-resource-management#aggregation-of-errors
    kind: reference
    note: "Why disposal errors aggregate into `SuppressedError` instead of replacing or dropping the original."
  - title: "MDN: SuppressedError.prototype.error and .suppressed"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SuppressedError/error
    kind: docs
    note: "`.error` is the error that was thrown last; `.suppressed` is the one it suppressed."
---

## Cleanup runs even when the block throws

The whole promise of `using` is that the disposer runs *no matter how the block ends* — normal completion, early `return`, or a thrown error. That last case is the one `try/finally` existed for, and `using` gives it to you without the boilerplate. When the body throws, the disposer still fires during the stack unwind, and only then does the error continue outward:

```console runnable
$ mkdir -p ~/lab/resource-management/errors

$ cd ~/lab/resource-management/errors

$ cat > runs.ts <<'EOF'
class Lock {
  [Symbol.dispose]() {
    console.log("released")
  }
}

function run() {
  using lock = new Lock()
  console.log("working")
  throw new Error("boom")
}

try {
  run()
} catch (e) {
  console.log("caught: " + (e as Error).message)
}
EOF

$ node runs.ts
working
released
caught: boom
```

The order tells the whole story. `working` prints, then the body throws, then `released` prints — the disposer ran *during* the throw — and only after that does the error reach the outer `catch` as `boom`. The lock was released whether the function succeeded or blew up, which is exactly the leak-proofing you wanted. No `finally` block, no chance of forgetting it.

```quiz
id: rm-err-runs
question: "A block throws before it finishes. What happens to the `using` resource declared in it?"
options:
  - text: "Its disposer runs during the unwind, then the error propagates"
    correct: true
  - "Its disposer is skipped because the block did not complete normally"
  - "The error is swallowed so the disposer can run"
  - "Disposal is deferred until the next event-loop tick"
explain: "`using` guarantees disposal on every exit path, including a throw. The disposer runs as the stack unwinds, and then the original error continues outward — you get both cleanup and the error."
```

## When the disposer throws too: SuppressedError

So disposal runs on a throw. But what if the *disposer itself* throws while the body has already thrown? Now there are two errors and only one can be the thing your `catch` receives. The language refuses to pick a winner and drop the loser. Instead it wraps them in a `SuppressedError`, whose two fields keep both: `.error` is the error thrown **most recently** (the disposer's), and `.suppressed` is the one it displaced (the body's):

```console runnable
$ cat > both.ts <<'EOF'
class Noisy {
  [Symbol.dispose]() {
    throw new Error("dispose failed")
  }
}

try {
  using n = new Noisy()
  throw new Error("body failed")
} catch (e) {
  const err = e as SuppressedError
  console.log("name: " + err.name)
  console.log("error: " + (err.error as Error).message)
  console.log("suppressed: " + (err.suppressed as Error).message)
}
EOF

$ node both.ts
name: SuppressedError
error: dispose failed
suppressed: body failed
```

The body threw `body failed` first; then, during the unwind, the disposer threw `dispose failed`. The disposal error is the newest, so it lands in `.error`; the original body error is not lost — it is preserved in `.suppressed`. Your `catch` sees one `SuppressedError`, and both failures are recoverable from it. This is strictly better than a plain `finally { ... }` that throws, which in classic JavaScript would replace the original error and lose it entirely.

```quiz
id: rm-err-which-field
question: "A `using` block's body throws, and then its disposer also throws. In the resulting `SuppressedError`, which field holds the body's error?"
options:
  - text: "`.suppressed` — the disposer's error is newer, so it takes `.error`"
    correct: true
  - "`.error` — the body threw first, so it is primary"
  - "Both fields hold it"
  - "Neither; the body error is discarded"
explain: "`.error` is always the most recently thrown error, which during an unwind is the disposer's. The earlier body error is displaced into `.suppressed`, so it is still available."
```

## Several failures chain

The same rule composes. If two disposers both throw, they are combined the same way — the later failure becomes `.error`, the earlier becomes `.suppressed` — so a stack of failing cleanups nests into a chain you can walk. Remember disposal is LIFO, so the resource declared *last* disposes *first*:

```console runnable
$ cat > two.ts <<'EOF'
class A {
  [Symbol.dispose]() {
    throw new Error("A failed")
  }
}
class B {
  [Symbol.dispose]() {
    throw new Error("B failed")
  }
}

function run() {
  using a = new A()
  using b = new B()
}

try {
  run()
} catch (e) {
  const err = e as SuppressedError
  console.log("name: " + err.name)
  console.log("error: " + (err.error as Error).message)
  console.log("suppressed: " + (err.suppressed as Error).message)
}
EOF

$ node two.ts
name: SuppressedError
error: A failed
suppressed: B failed
```

`b` disposes first (LIFO) and throws `B failed`. Then `a` disposes and throws `A failed`; because a failure is already pending, the new one wraps it — `A failed` (newest) becomes `.error`, `B failed` becomes `.suppressed`. With three or more, `.suppressed` would itself be a `SuppressedError`, nesting one level per additional failure, so no error in the chain is ever dropped. You rarely need to walk the whole chain, but when a cleanup path misbehaves, every failure is there to inspect rather than one silently winning.

```mistakes
- **Assuming a thrown disposer hides the real error.** It does not — the original goes into `.suppressed`. Catch a `SuppressedError` and read both fields before concluding what failed.
- **Expecting `.error` to be the first failure.** `.error` is the *most recent* one; the earlier failure is in `.suppressed`. During an unwind, the disposer's error is newer than the body's.
- **Treating `.suppressed` as always a plain `Error`.** With three or more failures it is another `SuppressedError`. Walk it if you need every cause.
- **Reaching back for `try/finally` to \"not lose errors\".** A throwing `finally` loses the original. `using` with `SuppressedError` is the construct that keeps both.
```

## Practice

```task
id: rm-err-guaranteed
title: Prove disposal runs on a throw
goal: |
  Work in `~/lab/resource-management/errors`. Write `guard.ts` with a class `Guard` whose disposer prints `cleaned up`. In a function `go()`, declare `using g = new Guard()`, print `in body`, then `throw new Error("stop")`. Call `go()` inside a `try`, and in the `catch` print `handled: ` followed by the error's message.

  The output must be exactly:

  ```
  in body
  cleaned up
  handled: stop
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/errors
hints:
  - 'The disposer is `[Symbol.dispose]() { console.log("cleaned up") }`.'
  - 'Throw *after* the `console.log("in body")` so the body starts before it fails.'
  - '`cleaned up` must print between `in body` and `handled: stop` — that proves the disposer ran during the unwind.'
checks:
  - name: Disposer runs during the throw
    run: cd /home/learner/lab/resource-management/errors && node guard.ts
    expect: |
      in body
      cleaned up
      handled: stop
solution: |
  cd ~/lab/resource-management/errors
  cat > guard.ts <<'EOF'
  class Guard {
    [Symbol.dispose]() {
      console.log("cleaned up")
    }
  }

  function go() {
    using g = new Guard()
    console.log("in body")
    throw new Error("stop")
  }

  try {
    go()
  } catch (e) {
    console.log("handled: " + (e as Error).message)
  }
  EOF
  node guard.ts
```

```task
id: rm-err-suppressed
title: Recover both errors from a SuppressedError
goal: |
  Still in `~/lab/resource-management/errors`, write `pair.ts`. Define a class `Flaky` whose disposer throws `new Error("cleanup broke")`. In a `try`, declare `using f = new Flaky()` and then `throw new Error("work broke")`. In the `catch`, treat the caught value as a `SuppressedError` and print two lines: `primary: ` + the `.error` message, and `original: ` + the `.suppressed` message.

  The output must be exactly:

  ```
  primary: cleanup broke
  original: work broke
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/errors
hints:
  - 'The disposer throws, and the body throws after declaring the resource.'
  - '`.error` is the newest error (the disposer''s, `cleanup broke`); `.suppressed` is the body''s (`work broke`).'
  - 'Cast with `const err = e as SuppressedError`, then read `err.error` and `err.suppressed`, each `as Error` to reach `.message`.'
checks:
  - name: Both errors are recovered from the SuppressedError
    run: cd /home/learner/lab/resource-management/errors && node pair.ts
    expect: |
      primary: cleanup broke
      original: work broke
solution: |
  cd ~/lab/resource-management/errors
  cat > pair.ts <<'EOF'
  class Flaky {
    [Symbol.dispose]() {
      throw new Error("cleanup broke")
    }
  }

  try {
    using f = new Flaky()
    throw new Error("work broke")
  } catch (e) {
    const err = e as SuppressedError
    console.log("primary: " + (err.error as Error).message)
    console.log("original: " + (err.suppressed as Error).message)
  }
  EOF
  node pair.ts
```
