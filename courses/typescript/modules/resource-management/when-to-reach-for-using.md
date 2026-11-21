---
id: when-to-reach-for-using
title: "When to use a using declaration"
summary: "With the mechanics in place, this lesson is about judgment. `using` replaces the `try` and `finally` pattern for cleanup, and it fits any resource whose lifetime is exactly one block, such as a file, a connection, a lock, a subscription, a temporary directory or a test fixture. Its one hard rule is that disposal belongs to the block, not to the object. A resource that must outlive its block is the one case where `using` is wrong, because it closes the resource too early without any error. This lesson compares `using` with the old pattern, names the resources that it suits and shows the one trap, returning a `using` resource, with two ways around it."
minutes: 24
objectives:
  - "See `using` as the direct replacement for cleanup in a `try` and `finally` pair"
  - "Recognize the resources whose lifetime is one block, which `using` fits"
  - "Spot the trap, a `using` resource returned from its function and already disposed of"
  - "Fix it in two ways, by letting the caller own the resource or by moving it out with a `DisposableStack`"
sources:
  - title: "TypeScript 5.2 Release Notes (Using Declarations)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: using"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/using
  - title: "MDN: try...catch (The finally Block)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/try...catch#the_finally_block
resources:
  - title: "TC39: Explicit Resource Management Proposal (Motivations)"
    url: https://github.com/tc39/proposal-explicit-resource-management#motivations
    kind: reference
    note: "The problems with cleanup by hand in `try` and `finally` blocks that `using` was designed to solve."
  - title: "MDN: Symbol.dispose"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/dispose
    kind: docs
    note: "The built-in symbol that makes a value usable with `using`."
---

## The pattern it replaces

Before `using`, the way to guarantee cleanup was a `try` block with a `finally` block. You acquire the resource, do the work in the `try` block and release the resource in the `finally` block. It works, but you write the release call by hand and far from the acquisition. In a function with several resources, the `finally` blocks nest one inside another. `using` builds the same pattern into the language. The release belongs to the declaration and runs when the block ends. The two forms behave the same:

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

Both functions print a `query` line and then `closed`. The `newWay` version is shorter and keeps the acquisition and the release on one line. Unlike a `finally` block written by hand, the release cannot be forgotten or put in the wrong place. Anywhere you would write `try { ... } finally { release() }`, a `using` says the same thing with less to get wrong. It works because the disposer is a method keyed by a built-in symbol, and [[symbols-and-well-known-symbols]] covers how those symbols work.

A resource is a good fit for `using` when its lifetime is exactly one block. Examples are a file handle open for one read, a database connection held for one transaction and a lock held while one section of code runs. An event subscription active while a component is mounted fits too, and so do a temporary directory that exists for one test and a fixture set up and removed around one test case. In each one, the acquisition and the release surround a single scope, which is the shape that `using` expresses.

```quiz
id: rm-choose-fit
question: "Which resource is the best fit for a `using` declaration?"
options:
  - text: "A database connection held for one transaction and then closed, because its lifetime is exactly one block"
    correct: true
  - "A connection pool that lives as long as the server, because `using` keeps a resource open until the program ends"
  - "A configuration object that is read once, because `using` frees memory that the object no longer needs"
  - "A global logger shared by every module, because `using` shares one resource between all of its callers"
explain: "`using` ties disposal to a block. A connection for one transaction is acquired and released around one block, which is the ideal case. A pool that lives as long as the server and a global logger outlive any single block, and a configuration object needs no cleanup at all, so `using` does not fit them."
```

## The one trap is a resource that outlives the block

The rule behind every good fit has another side. Disposal belongs to the block, not to the object. As soon as the program leaves the block, the resource is disposed of, even if something outside the block still holds a reference to it. So `using` goes wrong for a resource that is meant to outlive the block that acquired it. The clearest case is returning a `using` resource from a function. It is disposed of on the way out, and the caller receives a resource that is already closed.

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

`closed` prints before `caller has conn`. The `using` disposed of `c` as `wrong()` returned, so by the time the caller holds `got`, it is already closed. No error is raised. The caller receives a closed resource and may fail much later with a confusing message. Never declare a value with `using` if you mean to return it or store it for later.

## Two ways out

If a resource must outlive the function that creates it, that function should not own it. The simplest fix is to leave `using` out of that function. Construct the resource and `return` it, and let the caller declare it with `using` in the scope where the caller uses it:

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

Now `closed` prints after `caller has conn` and before `after`. The connection lives through the block of the caller and is disposed of when that block ends, by the code that used it. The other way around the trap is for a builder that acquires several resources and must hand them all over. The disposablestack lesson covers it, a `DisposableStack` with `.move()`, which transfers ownership out of the builder instead of disposing of the resources on the way out. Either way, the scope that uses the resource is the scope that should declare it with `using`. When cleanup fails, the failures arrive as the `SuppressedError` from the ordering-and-errors lesson, and [[errors-and-result-types]] covers error handling more broadly.

```quiz
id: rm-choose-return
question: "A factory function declares `using c = new Conn()` and then `return c`. What does the caller receive?"
options:
  - text: "A connection that is already disposed of, because `c` was disposed of as the function returned"
    correct: true
  - "A live connection, because `using` waits until the caller is done with it"
  - "Nothing, because returning a `using` resource is a compile error"
  - "A second, new connection, because `using` creates a copy for the caller"
explain: "Disposal belongs to the block, so `c` is disposed of when the block of the function ends, before the caller uses it. The fix is to not own it there. Return a resource without `using` and let the caller declare it with `using`, or move it out of a `DisposableStack` with `.move()`."
```

```mistakes
- **Declaring a long-lived resource with `using`.** A pool or a single shared instance that lives as long as the program has no single block to tie disposal to. Manage its lifetime with explicit calls, and keep `using` for resources that live for one block.
- **Returning or storing a `using` resource.** It is disposed of when its block ends, so the caller or the field gets a closed resource. Let the owner declare it, or move it out of a `DisposableStack` with `.move()`.
- **Writing `try` and `finally` out of habit.** For a single resource that lives for one block, `using` is shorter and cannot be forgotten. Keep `finally` for cleanup that is not tied to a resource.
- **Forgetting that the resource must be disposable.** `using` needs `[Symbol.dispose]`, and `await using` can also use `[Symbol.asyncDispose]`. A plain object gives a compile error, as the first two lessons of this module showed.
```

## Practice

```task
id: rm-choose-convert
title: Release a transaction with using
goal: |
  Work in `~/lab/resource-management/choosing`. Write `convert.ts` with three parts, in this order:

  - A class `Txn` whose `[Symbol.dispose]()` method prints `rolled back or committed`.
  - A function `transfer()` that declares `using t = new Txn()` and prints `transferring`.
  - A call to `transfer()`.

  This is the cleanup that a `try` and `finally` pair would do, written as one declaration with no release call. The output of `node convert.ts` must be exactly:

  ```
  transferring
  rolled back or committed
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/choosing
hints:
  - 'The disposer prints `rolled back or committed`.'
  - 'Declare the transaction with `using t = new Txn()` inside `transfer`.'
  - 'The disposer line must print after `transferring` without a release call in the code.'
checks:
  - name: The using declaration releases the transaction when the function ends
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
  Work in `~/lab/resource-management/choosing`. Write `own.ts`, which avoids the return trap, with three parts, in this order:

  - A class `Session` whose disposer prints `ended`.
  - A function `openSession(): Session` that constructs a `Session` and returns it, with no `using` inside it.
  - A bare `{ ... }` block that declares `using s = openSession()` and prints `in session`, followed by a line after the block that prints `done`.

  `ended` must come after `in session` and before `done`, because the session lives through the block of the caller and is not disposed of early inside `openSession`. The output of `node own.ts` must be exactly:

  ```
  in session
  ended
  done
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/choosing
hints:
  - '`openSession` must not declare `using`. It returns a plain `new Session()`, so the caller owns it.'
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
