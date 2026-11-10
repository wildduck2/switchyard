---
id: when-to-reach-for-using
title: "When to reach for using"
summary: "Now that the mechanics are in hand, the judgment: `using` is the modern replacement for the `try/finally` cleanup idiom, and it fits any resource whose lifetime is exactly one block — a file, a connection, a lock, a subscription, a temp directory, a test fixture. Its one hard rule is that disposal is tied to the block, not to the object, so a resource that must outlive the block is the one case where `using` is wrong and silently closes things too early. This lesson lines `using` up against the old idiom, names the resources it suits, and walks the one trap — returning a `using` resource — and the two ways out of it."
minutes: 24
objectives:
  - "See `using` as the direct replacement for the `try/finally` disposal idiom"
  - "Recognize the resources whose lifetime is one block — the right fit"
  - "Spot the trap: a `using` resource returned from its function is already disposed"
  - "Fix it two ways: let the caller own the resource, or move it out with a `DisposableStack`"
sources:
  - title: "TypeScript 5.2 release notes: using declarations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: using"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/using
  - title: "MDN: try...finally"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/try...catch#the_finally_block
resources:
  - title: "TC39: Explicit Resource Management — motivation"
    url: https://github.com/tc39/proposal-explicit-resource-management#motivations
    kind: reference
    note: "The problems with manual `try/finally` cleanup that `using` was designed to solve."
  - title: "MDN: Symbol.dispose"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/dispose
    kind: docs
    note: "The well-known symbol that makes a value usable with `using`."
---

## The idiom it replaces

Before `using`, the way to guarantee cleanup was `try/finally`: acquire the resource, do the work in the `try`, release it in the `finally`. It works, but you write the release call by hand, you write it far from the acquisition, and in a function with several resources the `finally` blocks nest into a staircase. `using` is the language-level version of that same pattern — acquire, and the release is attached to the declaration, run automatically at block exit. The two produce identical behavior:

```console runnable
$ mkdir -p ~/lab/resource-management/choosing

$ cd ~/lab/resource-management/choosing

$ cat > compare.ts <<'EOF'
class Conn {
  [Symbol.dispose]() {
    console.log("closed")
  }
}

function oldWay() {
  const c = new Conn()
  try {
    console.log("query (old)")
  } finally {
    c[Symbol.dispose]()
  }
}

function newWay() {
  using c = new Conn()
  console.log("query (new)")
}

oldWay()
newWay()
EOF

$ node compare.ts
query (old)
closed
query (new)
closed
```

Both functions print `query` then `closed`. The `newWay` version is three lines shorter, keeps acquisition and release on one line, and — unlike a hand-written `finally` — cannot be forgotten or reordered. That is the case for reaching for it: anywhere you would have written `try { ... } finally { release() }`, a `using` says the same thing with less to get wrong. The disposer being a well-known symbol method is what makes this work; that machinery is covered in [[symbols-and-well-known-symbols]].

A resource is a good fit for `using` when its lifetime is **exactly one block**: a file handle open for the length of a read, a database connection held for one transaction, a lock held across a critical section, an event subscription active while a component is mounted, a temporary directory that exists for one test, a fixture set up and torn down around one case. In each, acquisition and release bracket a single scope, which is precisely the shape `using` encodes.

```quiz
id: rm-choose-fit
question: "Which resource is the best fit for a `using` declaration?"
options:
  - text: "A database connection held for the duration of one transaction, then closed"
    correct: true
  - "A connection pool that lives for the whole lifetime of the server"
  - "A configuration object that is read once and never needs cleanup"
  - "A global logger shared by every module"
explain: "`using` ties disposal to a block. A transaction-scoped connection is acquired and released around one block — the ideal case. A server-lifetime pool, a cleanup-free value, and a global all outlive any single block, so `using` does not fit them."
```

## The one trap: a resource that outlives the block

The hard rule behind every good fit is the flip side of the feature: disposal is tied to the **block**, not to the object. The instant control leaves the block, the resource is disposed — even if something outside the block still holds a reference to it. So the one place `using` goes wrong is a resource meant to *outlive* the block that acquired it. The sharpest version is returning a `using` resource from a function: it is disposed on the way out, and the caller receives a corpse.

```console runnable
$ cat > wrong.ts <<'EOF'
class Conn {
  [Symbol.dispose]() {
    console.log("closed")
  }
}

function wrong(): Conn {
  using c = new Conn()
  console.log("made conn")
  return c
}

const got = wrong()
console.log("caller has conn")
EOF

$ node wrong.ts
made conn
closed
caller has conn
```

Look at the order: `closed` prints *before* `caller has conn`. The `using` disposed `c` as `wrong()` returned, so by the time the caller holds `got`, it is already closed. No error is raised — the caller just gets a dead resource and may fail much later with a confusing message. This is the trap to internalize: never declare with `using` something you intend to hand back or store for later.

## Two ways out

If a resource must outlive the function that creates it, the function should not own it. The simplest fix is to not use `using` there at all — construct and `return` the resource plainly, and let the *caller* bind it with `using` in the scope where it is actually used:

```console runnable
$ cat > right.ts <<'EOF'
class Conn {
  [Symbol.dispose]() {
    console.log("closed")
  }
}

function makeConn(): Conn {
  return new Conn()
}

{
  using c = makeConn()
  console.log("caller has conn")
}
console.log("after")
EOF

$ node right.ts
caller has conn
closed
after
```

Now `closed` prints after `caller has conn` and before `after` — the connection lives through the caller's block and is disposed when *that* block ends, by the owner that actually used it. The other way out, for when a builder acquires several resources and must hand the whole bundle over, is `DisposableStack` with `.move()`, which transfers ownership out of the builder instead of disposing on exit — the previous lesson covers it. Either way the principle is the same: the scope that *uses* the resource is the scope that should `using` it. When cleanup needs to report failures, those surface as the `SuppressedError` from the previous lesson, which ties into the broader error story in [[errors-and-result-types]].

```quiz
id: rm-choose-return
question: "A factory function declares `using c = new Conn()` and then `return c`. What does the caller receive?"
options:
  - text: "An already-disposed connection — `c` was disposed as the function returned"
    correct: true
  - "A live connection; `using` waits until the caller is done with it"
  - "A compile error; you cannot return a `using` resource"
  - "A fresh, second connection created for the caller"
explain: "Disposal is tied to the block, so `c` is disposed when the function's block exits — before the caller ever uses it. The fix is to not own it there: return a plainly-constructed resource and let the caller `using` it, or `move()` it out of a `DisposableStack`."
```

```mistakes
- **Using `using` for a long-lived resource.** A pool or singleton that lives for the whole program has no single block to tie disposal to. Manage its lifetime explicitly; `using` is for block-scoped resources.
- **Returning or storing a `using` resource.** It is disposed at block exit, so the caller or the field gets a dead resource. Let the owner declare it, or `move()` it out of a `DisposableStack`.
- **Writing `try/finally` out of habit.** For a single block-scoped resource, `using` is shorter and cannot be forgotten. Keep `try/finally` for control flow that is not resource cleanup.
- **Forgetting the resource must be disposable.** `using` needs `[Symbol.dispose]` (or `[Symbol.asyncDispose]` for `await using`); a plain object gives a compile error, as the first two lessons showed.
```

## Practice

```task
id: rm-choose-convert
title: Convert try/finally to using
goal: |
  Work in `~/lab/resource-management/choosing`. Write `convert.ts`. Define a class `Txn` whose `[Symbol.dispose]()` prints `rolled back or committed`. Write a function `transfer()` that declares `using t = new Txn()` and prints `transferring`. Call `transfer()`.

  The output must be exactly:

  ```
  transferring
  rolled back or committed
  ```

  (This is the `try/finally` cleanup idiom written the modern way — one declaration, automatic release.)
setup: |
  mkdir -p /home/learner/lab/resource-management/choosing
hints:
  - 'The disposer prints `rolled back or committed`.'
  - 'Declare the transaction with `using t = new Txn()` inside `transfer`.'
  - 'The disposer line must print after `transferring`, automatically, with no explicit release call.'
checks:
  - name: using replaces the try/finally idiom
    run: cd /home/learner/lab/resource-management/choosing && node convert.ts
    expect: |
      transferring
      rolled back or committed
solution: |
  cd ~/lab/resource-management/choosing
  cat > convert.ts <<'EOF'
  class Txn {
    [Symbol.dispose]() {
      console.log("rolled back or committed")
    }
  }

  function transfer() {
    using t = new Txn()
    console.log("transferring")
  }

  transfer()
  EOF
  node convert.ts
```

```task
id: rm-choose-ownership
title: Give ownership to the caller
goal: |
  Still in `~/lab/resource-management/choosing`, write `own.ts` that fixes the return trap. Define a class `Session` whose disposer prints `ended`. Write `openSession(): Session` that just constructs and returns a `Session` (no `using` inside it). In a block, declare `using s = openSession()` and print `in session`. After the block, print `done`.

  The output must be exactly:

  ```
  in session
  ended
  done
  ```

  (`ended` must come after `in session` and before `done` — the session lives through the caller's block, not disposed early inside `openSession`.)
setup: |
  mkdir -p /home/learner/lab/resource-management/choosing
hints:
  - '`openSession` must NOT declare `using` — it returns a plain `new Session()` so the caller owns it.'
  - 'The caller declares `using s = openSession()`.'
  - 'If `ended` prints before `in session`, you used `using` inside `openSession` by mistake.'
checks:
  - name: The caller owns and disposes the session
    run: cd /home/learner/lab/resource-management/choosing && node own.ts
    expect: |
      in session
      ended
      done
solution: |
  cd ~/lab/resource-management/choosing
  cat > own.ts <<'EOF'
  class Session {
    [Symbol.dispose]() {
      console.log("ended")
    }
  }

  function openSession(): Session {
    return new Session()
  }

  {
    using s = openSession()
    console.log("in session")
  }
  console.log("done")
  EOF
  node own.ts
```
