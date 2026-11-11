---
id: disposablestack
title: "DisposableStack"
summary: "A `using` declaration binds one resource to one name, which is awkward when the number of resources is decided at runtime — a loop opening N files, a resource acquired only inside an `if`, a half-built object that must roll back its already-acquired parts if a later step throws. `DisposableStack` is the container for exactly those cases: it collects disposers and runs them all, LIFO, when the stack itself is disposed. This lesson uses `.use()` and `.defer()` to pile cleanup onto a stack, then `.move()` to hand a fully-built stack out of the function that constructed it without disposing it on the way out."
minutes: 28
objectives:
  - "Collect several resources into a `DisposableStack` and dispose them together, LIFO"
  - "Register a plain callback with `.defer()`"
  - "Use `.move()` to transfer ownership of a stack out of its builder"
  - "See how `.move()` makes a multi-step constructor roll back safely on a mid-build throw"
  - "Know that `AsyncDisposableStack` is the `await using` counterpart"
sources:
  - title: "TypeScript 5.2 release notes: DisposableStack"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: DisposableStack"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/DisposableStack
  - title: "MDN: DisposableStack.prototype.move"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/DisposableStack/move
resources:
  - title: "TC39: Explicit Resource Management — DisposableStack"
    url: https://github.com/tc39/proposal-explicit-resource-management#disposablestack
    kind: reference
    note: "The proposal's container type, with `use`, `adopt`, `defer`, `move`, and `dispose`."
  - title: "MDN: AsyncDisposableStack"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncDisposableStack
    kind: docs
    note: "The async container, disposed by `await using` through its `Symbol.asyncDispose` method."
---

## When one name per resource is not enough

`using` is a *declaration*: it names exactly one resource and disposes it when the block exits. That is perfect when you know statically what you are opening. But some resources are decided at runtime — you open a file only if a flag is set, or you loop over a list and open one connection per entry. You cannot write a `using` for a resource you might not acquire, or for a count you do not know. `DisposableStack` is the escape hatch: it is itself a `Disposable`, so you declare the stack with `using`, and then push disposers onto it however your control flow dictates. When the stack is disposed, everything on it is disposed, last-in-first-out.

`.use(resource)` adds an already-disposable value; `.defer(callback)` adds a plain function to run at cleanup:

```console runnable
$ mkdir -p ~/lab/resource-management/stack

$ cd ~/lab/resource-management/stack

$ cat > collect.ts <<'EOF'
function resource(name: string): Disposable {
  console.log("open " + name)
  return {
    [Symbol.dispose]() {
      console.log("close " + name)
    },
  }
}

{
  using stack = new DisposableStack()
  stack.use(resource("one"))
  stack.use(resource("two"))
  stack.defer(() => console.log("deferred cleanup"))
  console.log("work with stack")
}
console.log("stack done")
EOF

$ node collect.ts
open one
open two
work with stack
deferred cleanup
close two
close one
stack done
```

Read the cleanup order from the bottom up. The `defer` callback was registered last, so it runs first; then `two`, then `one`. The stack is a LIFO of everything pushed onto it, disposed as a group the moment the `using stack` block exits — exactly the ordering you would get from three separate `using` declarations, but assembled dynamically. Use `.use()` for a value that already has `[Symbol.dispose]`, and `.defer()` for cleanup that is just a function to call, like deleting a temp file or clearing a flag.

```quiz
id: rm-stack-order
question: "In the example, why does `deferred cleanup` print before `close two` and `close one`?"
options:
  - text: "The stack disposes last-in-first-out, and the deferred callback was registered last"
    correct: true
  - "`.defer()` callbacks always run before `.use()` resources"
  - "Deferred callbacks run on a separate microtask that finishes first"
  - "The stack disposes in registration order, and defer was first"
explain: "A `DisposableStack` disposes everything on it in reverse registration order. The `defer` callback was pushed last, so it is disposed first, ahead of `two` and then `one`."
```

## Handing a stack out with .move()

Here is the problem `.move()` solves. Imagine a factory function that acquires several resources and bundles them into one object for the caller. If any step after the first acquisition throws, the already-acquired resources leak — the function returns abnormally and nothing cleans them up. You want the half-built state cleaned up *on a throw*, but handed to the caller intact *on success*. `.move()` is that switch: it empties the current stack into a brand-new stack and returns it, leaving the original empty so its own disposal at block exit does nothing.

The pattern is: build onto a local `using temp` stack, and `return temp.move()` only once everything succeeded:

```console runnable
$ cat > build.ts <<'EOF'
function makeResource(name: string): Disposable {
  return {
    [Symbol.dispose]() {
      console.log("close " + name)
    },
  }
}

function build(): DisposableStack {
  using temp = new DisposableStack()
  temp.use(makeResource("db"))
  temp.use(makeResource("cache"))
  console.log("built ok, moving out")
  return temp.move()
}

{
  using owned = build()
  console.log("using the moved stack")
}
console.log("end")
EOF

$ node build.ts
built ok, moving out
using the moved stack
close cache
close db
end
```

Follow the ownership. Inside `build`, `temp` holds `db` and `cache`. If the second `makeResource` had thrown, `temp`'s disposal at the function's exit would have closed `db` — no leak. But everything succeeded, so `temp.move()` transfers both resources into the returned stack and empties `temp`; when `temp`'s `using` fires on the way out, there is nothing left to close. The caller's `using owned` now owns `db` and `cache`, and disposes them (LIFO: cache, then db) when *its* block ends. The resources were closed exactly once, by whoever ended up owning them. That is the guarantee `.move()` buys: **safe transfer of ownership across a function boundary**.

```quiz
id: rm-stack-move
question: "What does `temp.move()` do?"
options:
  - text: "Transfers every registered disposer into a new stack and empties `temp`, so `temp`'s own disposal becomes a no-op"
    correct: true
  - "Immediately disposes everything in `temp` and returns nothing useful"
  - "Returns a shallow copy, leaving both stacks owning the same resources"
  - "Reverses the disposal order of the resources"
explain: "`.move()` hands all of `temp`'s disposers to a fresh stack and clears `temp`. The resources are now owned by the returned stack, and `temp` disposing at block exit does nothing. This lets a builder clean up on an early throw but transfer ownership on success."
```

## The async stack

`DisposableStack` has an asynchronous twin, `AsyncDisposableStack`, for collecting `AsyncDisposable` resources and plain async callbacks. It is itself an `AsyncDisposable`, so you declare it with `await using`, and its `.use()` / `.defer()` / `.move()` work the same way — disposal awaits each `[Symbol.asyncDispose]()` in turn, LIFO. Reach for it whenever the resources you are collecting dynamically need asynchronous cleanup:

```console runnable
$ cat > astack.ts <<'EOF'
function conn(name: string): AsyncDisposable {
  console.log("open " + name)
  return {
    async [Symbol.asyncDispose]() {
      console.log("close " + name)
    },
  }
}

async function main() {
  await using stack = new AsyncDisposableStack()
  stack.use(conn("a"))
  stack.use(conn("b"))
  console.log("work")
}

main().then(() => console.log("done"))
EOF

$ node astack.ts
open a
open b
work
close b
close a
done
```

Same shape as the synchronous stack, with `await using` and `[Symbol.asyncDispose]`. Between the two stacks and the two declaration forms, you can manage any mix of statically- and dynamically-acquired resources, sync or async, and still get deterministic LIFO cleanup.

```mistakes
- **Reaching for a `DisposableStack` when a plain `using` would do.** If you know statically what you are opening, a `using` per resource is clearer. The stack is for runtime-decided or looped resources.
- **Returning the stack without `.move()`.** Returning `temp` directly still disposes it at the function's exit, closing everything before the caller can use it. `return temp.move()` transfers ownership instead.
- **Mixing async resources into a plain `DisposableStack`.** Its disposal is synchronous and will not await `[Symbol.asyncDispose]()`. Use `AsyncDisposableStack` with `await using`.
- **Forgetting `.defer()` exists.** Not every cleanup is an object with `[Symbol.dispose]`. For a one-line teardown (delete a temp file, clear a flag), `.defer(() => ...)` is the direct way.
```

## Practice

```task
id: rm-stack-loop
title: Collect a runtime number of resources
goal: |
  Work in `~/lab/resource-management/stack`. Write `loop.ts` that:
  - defines `open(name: string): Disposable` which prints `open <name>` immediately and whose disposer prints `close <name>`;
  - in a block, declares `using stack = new DisposableStack()`, then loops over `["x", "y", "z"]` calling `stack.use(open(name))` for each;
  - prints `working` after the loop.

  Because disposal is LIFO, the output must be exactly:

  ```
  open x
  open y
  open z
  working
  close z
  close y
  close x
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/stack
hints:
  - 'The disposer object is `{ [Symbol.dispose]() { ... } }`.'
  - 'Push each resource with `stack.use(open(name))` inside a `for (const name of [...])` loop.'
  - 'LIFO means the last opened (`z`) closes first.'
checks:
  - name: Resources collected and disposed LIFO
    run: cd /home/learner/lab/resource-management/stack && node loop.ts
    expect: |
      open x
      open y
      open z
      working
      close z
      close y
      close x
solution: |
  cd ~/lab/resource-management/stack
  cat > loop.ts <<'EOF'
  function open(name: string): Disposable {
    console.log("open " + name)
    return {
      [Symbol.dispose]() {
        console.log("close " + name)
      },
    }
  }

  {
    using stack = new DisposableStack()
    for (const name of ["x", "y", "z"]) {
      stack.use(open(name))
    }
    console.log("working")
  }
  EOF
  node loop.ts
```

```task
id: rm-stack-move-build
title: Transfer ownership out of a builder
goal: |
  Still in `~/lab/resource-management/stack`, write `factory.ts` that:
  - defines `part(name: string): Disposable` whose disposer prints `close <name>`;
  - defines `assemble(): DisposableStack` that declares `using temp = new DisposableStack()`, adds `part("primary")` and `part("secondary")`, prints `assembled`, and returns `temp.move()`;
  - in a block, declares `using product = assemble()` and prints `using product`.

  The output must be exactly:

  ```
  assembled
  using product
  close secondary
  close primary
  ```

  (The resources must close when the caller's block ends, not when `assemble` returns — that is what `.move()` guarantees.)
setup: |
  mkdir -p /home/learner/lab/resource-management/stack
hints:
  - 'Return `temp.move()`, not `temp`. Returning `temp` directly would close both parts before the caller runs.'
  - 'The caller disposes LIFO, so `secondary` closes before `primary`.'
  - 'If you see the closes print before `using product`, you returned the stack without `.move()`.'
checks:
  - name: Ownership transfers and disposal happens at the caller
    run: cd /home/learner/lab/resource-management/stack && node factory.ts
    expect: |
      assembled
      using product
      close secondary
      close primary
solution: |
  cd ~/lab/resource-management/stack
  cat > factory.ts <<'EOF'
  function part(name: string): Disposable {
    return {
      [Symbol.dispose]() {
        console.log("close " + name)
      },
    }
  }

  function assemble(): DisposableStack {
    using temp = new DisposableStack()
    temp.use(part("primary"))
    temp.use(part("secondary"))
    console.log("assembled")
    return temp.move()
  }

  {
    using product = assemble()
    console.log("using product")
  }
  EOF
  node factory.ts
```
