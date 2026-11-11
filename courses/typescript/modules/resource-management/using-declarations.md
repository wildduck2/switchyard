---
id: using-declarations
title: "using declarations"
summary: "The `using` keyword turns a `Disposable` into a resource the language cleans up for you: declare `using x = resource()` and when the enclosing block ends — by reaching the bottom, by `return`, or by a thrown error — the runtime calls `x[Symbol.dispose]()` automatically. This lesson replaces hand-written cleanup with `using`, watches disposal happen in reverse declaration order, and proves it still runs when the block exits early or throws."
minutes: 25
objectives:
  - "Declare a resource with `using` and let the block dispose it"
  - "See disposal run in reverse declaration order (LIFO)"
  - "Confirm disposal happens on an early `return` and on a thrown error"
  - "Know that `using` binds a block-scoped, `const`-like name"
  - "Read `TS2850` when a `using` initializer is not disposable"
sources:
  - title: "TypeScript 5.2 release notes: using declarations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: using"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/using
  - title: "TC39: Explicit Resource Management — semantics"
    url: https://github.com/tc39/proposal-explicit-resource-management#semantics
resources:
  - title: "MDN: block statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/block
    kind: docs
    note: "A `using` name is scoped to the nearest enclosing block, like `let`/`const`. Disposal is tied to that block's exit, which is why a bare `{ ... }` block is a useful way to bound a resource's lifetime."
  - title: "TypeScript 5.2 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html
    kind: reference
    note: "The full write-up of the feature, including the down-level transform the compiler emits for older targets and the exact disposal order."
---

## Let the block do the cleanup

In the previous lesson we called `[Symbol.dispose]()` by hand. That is fragile — forget the call, or exit the function on a path that skips it, and the resource leaks. The `using` keyword removes the call entirely. Declare a resource with `using` instead of `const`, and the runtime disposes it automatically when the enclosing block ends:

```console runnable
$ mkdir -p ~/lab/resource-management/using

$ cd ~/lab/resource-management/using

$ cat > block.ts <<'EOF'
class Handle {
  name: string
  constructor(name: string) {
    this.name = name
    console.log("open " + name)
  }
  [Symbol.dispose]() {
    console.log("close " + this.name)
  }
}

{
  using a = new Handle("a.txt")
  using b = new Handle("b.txt")
  console.log("work")
}
console.log("done")
EOF

$ node block.ts
open a.txt
open b.txt
work
close b.txt
close a.txt
done
```

Read the order carefully. The two handles open top to bottom — `a` then `b`. At the closing brace, both are disposed, but in **reverse**: `close b.txt` before `close a.txt`. Disposal is **LIFO** — last declared, first disposed — because a later resource may depend on an earlier one, so the later one must be torn down first. This is the same discipline as nested `try`/`finally`, but you get it from one keyword and no indentation.

Notice too that `done` prints *after* both closes. The disposers run at the block's closing brace, before control moves past it. The bare `{ ... }` block here is deliberate: a `using` name is block-scoped like `const`, so wrapping the resource in its own block bounds its lifetime exactly.

```quiz
id: rm-using-order
question: "Two resources are declared `using a` then `using b` in the same block. In what order are they disposed at the end?"
options:
  - text: "`b` first, then `a` — reverse declaration order (LIFO)"
    correct: true
  - "`a` first, then `b` — declaration order"
  - "In parallel, order unspecified"
  - "Only `b`; `a` is disposed by the garbage collector"
explain: "Disposal runs last-in-first-out: the most recently declared resource is disposed first. A later resource may depend on an earlier one, so tearing down in reverse keeps dependencies valid during cleanup."
```

## It runs on every exit — including early and thrown

The reason `using` is safer than a manual call is that the runtime disposes on *every* way out of the block, not just the happy path. Take an early `return`: the resource is still disposed before the function hands back its value.

```console runnable
$ cat > early.ts <<'EOF'
class Lock {
  [Symbol.dispose]() {
    console.log("release lock")
  }
}

function withLock(fail: boolean): string {
  using lock = new Lock()
  console.log("acquired lock")
  if (fail) {
    return "early exit"
  }
  return "normal exit"
}

console.log(withLock(true))
console.log(withLock(false))
EOF

$ node early.ts
acquired lock
release lock
early exit
acquired lock
release lock
normal exit
```

Both calls release the lock — `release lock` prints before the returned string in each case, on the early path and the normal one alike. A thrown error is covered too. The disposer runs as the exception unwinds, before any `catch` higher up sees it:

```console runnable
$ cat > throws.ts <<'EOF'
class Lock {
  [Symbol.dispose]() {
    console.log("release lock")
  }
}

function risky() {
  using lock = new Lock()
  console.log("have lock")
  throw new Error("boom")
}

try {
  risky()
} catch (e) {
  console.log("caught: " + (e as Error).message)
}
EOF

$ node throws.ts
have lock
release lock
caught: boom
```

`release lock` lands between `have lock` and `caught: boom`: the lock is freed as the stack unwinds, then the error propagates. This is the whole promise of `using` — the cleanup is attached to the resource's scope, so no exit path, however abrupt, can skip it.

## A const-like binding, and what it accepts

A `using` name behaves like `const`: it is block-scoped and you cannot reassign it. Its initializer must be disposable — an object with a `[Symbol.dispose]()` method — or else `null` or `undefined` (a convenient no-op for an optional resource). Anything else is rejected before it runs:

```console runnable
$ cat > bad.ts <<'EOF'
using n = 42
EOF

$ tsc --lib esnext,dom --noEmit bad.ts
bad.ts(1,11): error TS2850: The initializer of a 'using' declaration must be either an object with a '[Symbol.dispose]()' method, or be 'null' or 'undefined'.
```

`TS2850` is specific to `using`: it checks the initializer at the declaration, not at some later use, and spells out the two things it accepts. The `null`/`undefined` allowance matters in practice — `using maybe = condition ? openThing() : undefined` is legal, and disposing `undefined` simply does nothing.

```quiz
id: rm-using-exit
question: "A function declares `using r = open()` and then hits a `throw` before the block ends. What happens to `r`?"
options:
  - text: "`r[Symbol.dispose]()` runs as the error unwinds, before any outer `catch`"
    correct: true
  - "`r` leaks — disposal only happens on a normal return"
  - "Disposal is skipped and logged as a warning"
  - "The throw is swallowed so disposal can finish"
explain: "`using` disposes on every exit from the block, including a thrown error. The disposer runs during unwinding, before the exception reaches an outer handler, exactly like a `finally`."
```

```mistakes
- **Reaching for a manual `[Symbol.dispose]()` call next to a `using`.** The keyword already calls it at block exit. Calling it yourself disposes twice.
- **Expecting declaration-order disposal.** It is reverse order — the last `using` is disposed first. Order your declarations so dependents come after what they depend on.
- **Putting a resource in too wide a block.** A `using` lives until its block ends. If you want it freed sooner, give it a narrower `{ ... }` block.
- **Passing a non-disposable to `using`.** `using x = 42` is `TS2850`. The initializer must have a `[Symbol.dispose]()` method, or be `null`/`undefined`.
```

## Practice

```task
id: rm-using-two
title: Dispose two resources in order
goal: |
  Work in `~/lab/resource-management/using`. Write `pair.ts` with a class `Res` that takes a `name: string`, prints `enter <name>` in its constructor, and prints `exit <name>` in its `[Symbol.dispose]()`. Inside a bare block, declare `using first = new Res("first")` then `using second = new Res("second")`, and print `body` between them and the block end.

  The output must be exactly:

  ```
  enter first
  enter second
  body
  exit second
  exit first
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/using
hints:
  - 'Wrap the two `using` declarations in a `{ ... }` block so disposal happens at the closing brace.'
  - 'Disposal is reverse order: `second` exits before `first`.'
  - 'Print `body` after the two declarations but still inside the block.'
checks:
  - name: Running it shows LIFO disposal
    run: cd /home/learner/lab/resource-management/using && node pair.ts
    expect: |
      enter first
      enter second
      body
      exit second
      exit first
solution: |
  cd ~/lab/resource-management/using
  cat > pair.ts <<'EOF'
  class Res {
    name: string
    constructor(name: string) {
      this.name = name
      console.log("enter " + name)
    }
    [Symbol.dispose]() {
      console.log("exit " + this.name)
    }
  }

  {
    using first = new Res("first")
    using second = new Res("second")
    console.log("body")
  }
  EOF
  node pair.ts
```

```task
id: rm-using-throw
title: Prove cleanup survives a throw
goal: |
  Still in `~/lab/resource-management/using`, write `safe.ts` with a class `Gate` whose `[Symbol.dispose]()` prints `closed`. Write a function that declares `using g = new Gate()`, prints `open`, then throws `new Error("fail")`. Call it inside a `try`/`catch` that prints `handled: <message>`.

  The output must be exactly:

  ```
  open
  closed
  handled: fail
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/using
hints:
  - 'The disposer runs as the error unwinds, so `closed` prints before the catch.'
  - 'In the catch, read the message with `(e as Error).message`.'
  - 'Order matters: open, then closed, then handled.'
checks:
  - name: Cleanup runs before the catch sees the error
    run: cd /home/learner/lab/resource-management/using && node safe.ts
    expect: |
      open
      closed
      handled: fail
solution: |
  cd ~/lab/resource-management/using
  cat > safe.ts <<'EOF'
  class Gate {
    [Symbol.dispose]() {
      console.log("closed")
    }
  }

  function run() {
    using g = new Gate()
    console.log("open")
    throw new Error("fail")
  }

  try {
    run()
  } catch (e) {
    console.log("handled: " + (e as Error).message)
  }
  EOF
  node safe.ts
```
