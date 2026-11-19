---
id: ordering-and-errors
title: "Ordering and errors"
summary: "`using` guarantees cleanup, so the disposer has to run even when the block that it protects throws. That raises a harder question, which is what happens when the cleanup itself throws, or when the body and a disposer both throw. The language answers with `SuppressedError`, a single error that carries the newest failure in `.error` and the one that it replaced in `.suppressed`. No failure is dropped, even in a chain of failing disposers. This lesson watches disposal run during a throw, reads a `SuppressedError` field by field and walks the nested errors that several failing disposers produce."
minutes: 26
objectives:
  - "Confirm that a disposer runs even when its block throws"
  - "Read the two fields of a `SuppressedError`, `.error` for the newest failure and `.suppressed` for the one that it replaced"
  - "See a body error and a disposal error combine instead of one hiding the other"
  - "Walk the nested `SuppressedError` objects that several failing disposers produce"
sources:
  - title: "TypeScript 5.2 Release Notes (Using Declarations)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: SuppressedError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SuppressedError
  - title: "MDN: using (Error Handling)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/using#error_handling
resources:
  - title: "TC39: Explicit Resource Management Proposal (Aggregation)"
    url: https://github.com/tc39/proposal-explicit-resource-management#aggregation
    kind: reference
    note: "Why disposal errors are combined into a `SuppressedError` instead of replacing or dropping the original error."
  - title: "MDN: SuppressedError.prototype.error"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/SuppressedError/error
    kind: docs
    note: "The `.error` property holds the error that was thrown last. Its sibling page covers `.suppressed`, which holds the error that it replaced."
---

## Cleanup runs even when the block throws

`using` promises that the disposer runs however the block ends, at its last line, at an early `return` or with a thrown error. The thrown error is the case that `try` and `finally` were made for, and `using` covers it without the extra code. When the body throws, the disposer still runs as the error leaves the block, and only then does the error continue outward:

```console runnable
$ mkdir -p ~/lab/resource-management/errors

$ cd ~/lab/resource-management/errors

$ cat > runs.ts <<'EOF'
class Mutex {
  [Symbol.dispose]() {
    console.log("released")
  }
}

function run() {
  using lock = new Mutex()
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

`working` prints, and then the body throws. `released` prints next, because the disposer ran during the throw. Only after that does the error reach the outer `catch`, which prints `caught: boom`. The lock is released whether the function succeeds or throws, so it cannot leak, and there is no `finally` block to forget.

```quiz
id: rm-err-runs
question: "A block throws before it finishes. What happens to the `using` resource declared in it?"
options:
  - text: "Its disposer runs and then the error continues outward, because `using` disposes on every way out of the block"
    correct: true
  - "Its disposer is skipped, because the block did not reach its last line"
  - "The error is discarded, because the disposer has to run to the end"
  - "Disposal waits for the next turn of the event loop, because a throw interrupts the current one"
explain: "`using` disposes on every way out of the block, including a throw. The disposer runs as the error leaves the block, and then the original error continues outward. You get both the cleanup and the error."
```

## When the disposer throws too

Disposal runs on a throw. If the disposer itself throws after the body has already thrown, there are two errors, and a `catch` receives only one value. The language does not keep one error and drop the other. It wraps both in a `SuppressedError`, whose two fields keep both. `.error` holds the error thrown most recently, which is the one from the disposer. `.suppressed` holds the one that it replaced, which is the one from the body:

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

The body threw `body failed` first, and then the disposer threw `dispose failed` while the first error was leaving the block. The disposal error is the newest, so it goes in `.error`. The body error is kept in `.suppressed`. The `catch` receives one `SuppressedError`, and both failures can be read from it. A `finally` block that throws does worse, because its error replaces the original error and the original is lost.

```quiz
id: rm-err-which-field
question: "The body of a `using` block throws, and then its disposer also throws. In the resulting `SuppressedError`, which field holds the error from the body?"
options:
  - text: "`.suppressed`, because the error from the disposer is newer and takes `.error`"
    correct: true
  - "`.error`, because the body threw first and its error comes first"
  - "Both fields, because the error is copied into each one"
  - "Neither, because the body error is discarded"
explain: "`.error` is always the most recently thrown error, which here is the one from the disposer. The earlier body error moves into `.suppressed`, so it is still available."
```

## Several failures chain

The same rule applies again. If two disposers both throw, they are combined in the same way. The later failure becomes `.error`, and the earlier one becomes `.suppressed`, so a series of failing cleanups nests into a chain that you can walk. Disposal runs in reverse order, so the resource declared last is disposed first:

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

`b` is disposed first and throws `B failed`. Then `a` is disposed and throws `A failed`. A failure is already pending, so the new one wraps it. `A failed`, the newest, becomes `.error`, and `B failed` becomes `.suppressed`.

With three failures, `.suppressed` is itself a `SuppressedError`, one level deeper for each extra failure. A loop can walk the chain until it reaches a plain error:

```console runnable
$ cat > three.ts <<'EOF'
function failing(name: string): Disposable {
  return {
    [Symbol.dispose]() {
      throw new Error(name + " failed")
    },
  }
}

function run() {
  using a = failing("A")
  using b = failing("B")
  using c = failing("C")
}

try {
  run()
} catch (e) {
  let err: unknown = e
  while (err instanceof SuppressedError) {
    console.log("error: " + (err.error as Error).message)
    err = err.suppressed
  }
  console.log("last: " + (err as Error).message)
}
EOF

$ node three.ts
error: A failed
error: B failed
last: C failed
```

`c` is disposed first, so `C failed` is the oldest error and sits at the bottom of the chain. `B failed` wraps it, and `A failed` wraps that. The outer `SuppressedError` has `A failed` in `.error`, and its `.suppressed` is a second `SuppressedError` with `B failed` in `.error` and `C failed` in `.suppressed`. Inside the loop, `err instanceof SuppressedError` narrows `err` from `unknown`, so `err.error` and `err.suppressed` type-check. No error in the chain is dropped. You rarely need the whole chain, but when cleanup goes wrong, every failure is there to inspect.

```mistakes
- **Assuming that a thrown disposer hides the real error.** It does not, because the original error goes into `.suppressed`. Catch the `SuppressedError` and read both fields before deciding what failed.
- **Expecting `.error` to be the first failure.** `.error` is the most recent one, and the earlier failure is in `.suppressed`. When the body has already thrown, the error from the disposer is the newer one.
- **Treating `.suppressed` as always a plain `Error`.** With three or more failures it is another `SuppressedError`. Walk it with an `instanceof` loop if you need every cause.
- **Going back to `try` and `finally` to keep every error.** A `finally` block that throws loses the original error. `using` with `SuppressedError` keeps both.
```

## Practice

```task
id: rm-err-guaranteed
title: Prove disposal runs on a throw
goal: |
  Work in `~/lab/resource-management/errors`. Write `guard.ts` with three parts, in this order:

  - A class `Guard` whose disposer prints `cleaned up`.
  - A function `go()` that declares `using g = new Guard()`, prints `in body` and then runs `throw new Error("stop")`.
  - A `try` block that calls `go()`, and a `catch` block that prints `handled: ` followed by the message of the error.

  The output of `node guard.ts` must be exactly:

  ```
  in body
  cleaned up
  handled: stop
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/errors
hints:
  - 'The disposer is `[Symbol.dispose]() { console.log("cleaned up") }`.'
  - 'Throw after the `console.log("in body")`, so that the body starts before it fails.'
  - '`cleaned up` must print between `in body` and `handled: stop`, which shows that the disposer ran during the throw.'
checks:
  - name: The disposer runs during the throw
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
  Work in `~/lab/resource-management/errors`. Write `pair.ts` with two parts, in this order:

  - A class `Flaky` whose disposer throws `new Error("cleanup broke")`.
  - A `try` block that declares `using f = new Flaky()` and then throws `new Error("work broke")`, and a `catch` block that treats the caught value as a `SuppressedError`. The `catch` block prints `primary: ` followed by the message of `.error`, and then `original: ` followed by the message of `.suppressed`.

  The output of `node pair.ts` must be exactly:

  ```
  primary: cleanup broke
  original: work broke
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/errors
hints:
  - 'The disposer throws, and the body throws after it declares the resource.'
  - '`.error` is the newest error, `cleanup broke` from the disposer, and `.suppressed` is `work broke` from the body.'
  - 'Cast with `const err = e as SuppressedError`, and then read `err.error` and `err.suppressed`, each with `as Error`, to reach `.message`.'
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
