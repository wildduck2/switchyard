---
id: using-declarations
title: "using declarations"
summary: "The `using` keyword turns a `Disposable` into a resource that the language cleans up for you. Declare `using x = resource()`, and when the enclosing block ends, the runtime calls `x[Symbol.dispose]()`. The block can end at its last line, at a `return` or with a thrown error. This lesson replaces cleanup by hand with `using`, watches disposal run in reverse order of declaration and shows that it still runs when the block returns early or throws."
minutes: 25
objectives:
  - "Declare a resource with `using` and let the block dispose of it"
  - "See disposal run in reverse order of declaration"
  - "Confirm that disposal happens on an early `return` and on a thrown error"
  - "Know that a `using` name is scoped to its block and cannot be reassigned, like a `const`"
  - "Read `TS2850` when a `using` initializer is not disposable"
sources:
  - title: "TypeScript 5.2 Release Notes (Using Declarations)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: using"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/using
  - title: "TC39: Explicit Resource Management Proposal (Semantics)"
    url: https://github.com/tc39/proposal-explicit-resource-management#semantics
resources:
  - title: "MDN: Block Statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/block
    kind: docs
    note: "A `using` name is scoped to the nearest enclosing block, like a `let` or a `const`. Disposal happens when that block ends, so a bare `{ ... }` block sets how long a resource lives."
  - title: "MDN: JavaScript Resource Management"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Resource_management
    kind: docs
    note: "A guide to the whole feature, with `using`, `await using`, `DisposableStack` and the way that errors combine during cleanup. The rest of this module covers the same ground."
---

## Let the block do the cleanup

The first lesson of this module called `[Symbol.dispose]()` by hand. A call by hand is easy to get wrong. Forget it, or leave the function on a path that skips it, and the resource leaks. The `using` keyword removes the call. Declare a resource with `using` instead of `const`, and the runtime disposes of it when the enclosing block ends:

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

The two handles open from top to bottom, `a` and then `b`. At the closing brace both are disposed in reverse order, so `close b.txt` prints before `close a.txt`. The resource declared last is the first one disposed. A later resource may depend on an earlier one, so the later one must be cleaned up first. Nested `try` and `finally` blocks give the same order, and `using` gives it with one keyword and no extra nesting.

`done` prints after both `close` lines. The disposers run at the closing brace of the block, before the program moves past it. The bare `{ ... }` block is there on purpose. A `using` name is scoped to its block like a `const`, so a block of its own sets exactly how long the resource lives.

```quiz
id: rm-using-order
question: "Two resources are declared `using a` then `using b` in the same block. In what order are they disposed at the end?"
options:
  - text: "`b` first and then `a`, because disposal runs in reverse order of declaration"
    correct: true
  - "`a` first and then `b`, because disposal follows the order of declaration"
  - "Both at once in no fixed order, because the disposers run in parallel"
  - "Only `b`, because the garbage collector disposes of `a` later"
explain: "Disposal runs from the last declaration to the first, so the resource declared last is disposed first. A later resource may depend on an earlier one, and the reverse order keeps each dependency valid while the later resource cleans up."
```

## It runs on every way out of the block

`using` is safer than a call by hand because the runtime disposes of the resource on every way out of the block, not only at its last line. An early `return` still disposes of the resource before the function returns its value.

```console runnable
$ cat > early.ts <<'EOF'
class Mutex {
  [Symbol.dispose]() {
    console.log("release lock")
  }
}

function withLock(fail: boolean): string {
  using lock = new Mutex()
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

Both calls release the lock. In each case `release lock` prints before the returned string, on the early path and on the normal one. A thrown error is covered too. The disposer runs as the error leaves the block, before a `catch` further up receives it:

```console runnable
$ cat > throws.ts <<'EOF'
class Mutex {
  [Symbol.dispose]() {
    console.log("release lock")
  }
}

function risky() {
  using lock = new Mutex()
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

`release lock` prints between `have lock` and `caught: boom`. The lock is released first, and then the error reaches the `catch`. The cleanup belongs to the scope of the resource, so no way out of the block can skip it.

The class is named `Mutex` and not `Lock` because the `dom` library, which this module adds for `console`, already declares a global `Lock` for the Web Locks API. A `class Lock` checked with `--lib esnext,dom` gives `TS2300: Duplicate identifier 'Lock'`.

## A `const`-like name and what it accepts

A `using` name behaves like a `const`. It is scoped to its block, and you cannot assign to it again:

```console runnable
$ cat > reassign.ts <<'EOF'
class Mutex {
  [Symbol.dispose]() {}
}

{
  using lock = new Mutex()
  lock = new Mutex()
}
EOF

$ tsc --lib esnext,dom --noEmit reassign.ts
reassign.ts(7,3): error TS2588: Cannot assign to 'lock' because it is a constant.
```

The position `(7,3)` points at `lock` on the line that assigns to it. `TS2588` is the error that a `const` gives, so the resource that the block disposes of is always the one that the declaration created.

The initializer must be disposable, which means an object with a `[Symbol.dispose]()` method, or else `null` or `undefined`. A `null` or `undefined` is allowed so that a resource can be optional. Anything else is rejected before it runs:

```console runnable
$ cat > bad.ts <<'EOF'
using n = 42
EOF

$ tsc --lib esnext,dom --noEmit bad.ts
bad.ts(1,11): error TS2850: The initializer of a 'using' declaration must be either an object with a '[Symbol.dispose]()' method, or be 'null' or 'undefined'.
```

The position `(1,11)` points at `42`. `TS2850` is specific to `using`. It checks the initializer at the declaration, not at a later use, and it names the two things that it accepts. The allowance for `null` and `undefined` is useful in practice. `using maybe = condition ? openThing() : undefined` is legal, and when the value is `undefined`, nothing is disposed.

```quiz
id: rm-using-exit
question: "A function declares `using r = open()` and then hits a `throw` before the block ends. What happens to `r`?"
options:
  - text: "`r[Symbol.dispose]()` runs before any outer `catch`, because `using` disposes of `r` on every way out of the block"
    correct: true
  - "`r` leaks, because disposal happens only on a normal return"
  - "Disposal is skipped and logged as a warning, because a thrown error cancels the cleanup"
  - "The error is discarded, because the disposer replaces it with its own result"
explain: "`using` disposes on every way out of the block, including a thrown error. The disposer runs before the error reaches an outer handler, in the same way as a `finally` block."
```

```mistakes
- **Calling `[Symbol.dispose]()` by hand on a `using` resource.** The keyword already calls it when the block ends, so a call by hand disposes of the resource twice.
- **Expecting disposal in the order of declaration.** The order is reversed, so the last `using` is disposed first. Declare each resource after the resources that it depends on.
- **Putting a resource in a block that is too wide.** A `using` resource lives until its block ends. To release it sooner, give it a smaller `{ ... }` block of its own.
- **Giving `using` a value that is not disposable.** `using x = 42` gives `TS2850`. The initializer must have a `[Symbol.dispose]()` method, or be `null` or `undefined`.
- **Naming a class `Lock` and checking with `dom`.** The `dom` library declares a global `Lock`, so the class gives `TS2300: Duplicate identifier 'Lock'`. Pick another name, such as `Mutex`.
```

## Practice

```task
id: rm-using-two
title: Dispose two resources in order
goal: |
  Work in `~/lab/resource-management/using`. Write `pair.ts` with two parts, in this order:

  - A class `Res` whose constructor takes a `name: string`, stores it and prints `enter` and the name, with a `[Symbol.dispose]()` method that prints `exit` and the name.
  - A bare `{ ... }` block that declares `using first = new Res("first")` and then `using second = new Res("second")`, and then prints `body`.

  The output of `node pair.ts` must be exactly:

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
  - 'Wrap the two `using` declarations in a `{ ... }` block so that disposal happens at the closing brace.'
  - 'Disposal runs in reverse order, so `second` exits before `first`.'
  - 'Print `body` after the two declarations, still inside the block.'
checks:
  - name: It disposes of the two resources in reverse order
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
  Work in `~/lab/resource-management/using`. Write `safe.ts` with three parts, in this order:

  - A class `Gate` whose `[Symbol.dispose]()` method prints `closed`.
  - A function that declares `using g = new Gate()`, prints `open` and then throws `new Error("fail")`.
  - A `try` block that calls the function, and a `catch` block that prints `handled: ` followed by the message of the error.

  The output of `node safe.ts` must be exactly:

  ```
  open
  closed
  handled: fail
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/using
hints:
  - 'The disposer runs as the error leaves the function, so `closed` prints before the `catch` block runs.'
  - 'In the `catch` block, read the message with `(e as Error).message`.'
  - 'The lines print in the order `open`, `closed` and `handled: fail`.'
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
