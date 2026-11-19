---
id: disposablestack
title: "DisposableStack"
summary: "A `using` declaration binds one resource to one name, which is awkward when the number of resources is decided at runtime. Examples are a loop that opens one file per entry, a resource acquired only inside an `if`, and a half-built object that must release the parts it already holds when a later step throws. `DisposableStack` is the container for those cases. It collects disposers and runs them all in reverse order when the stack itself is disposed. This lesson adds cleanup to a stack with `.use()` and `.defer()`. It then uses `.move()` to hand a finished stack out of the function that built it without disposing of it on the way out."
minutes: 28
objectives:
  - "Collect several resources into a `DisposableStack` and dispose of them together in reverse order"
  - "Register a plain callback with `.defer()`"
  - "Use `.move()` to transfer ownership of a stack out of its builder"
  - "See a builder that uses `.move()` release its parts when a step throws"
  - "Know that `AsyncDisposableStack` is the version for `await using`"
sources:
  - title: "TypeScript 5.2 Release Notes (Using Declarations)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: DisposableStack"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/DisposableStack
  - title: "MDN: DisposableStack.prototype.move"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/DisposableStack/move
resources:
  - title: "TC39: Explicit Resource Management Proposal (Container Objects)"
    url: https://github.com/tc39/proposal-explicit-resource-management#the-disposablestack-and-asyncdisposablestack-container-objects
    kind: reference
    note: "The container types of the proposal, with `use`, `adopt`, `defer`, `move` and `dispose`. `adopt` registers a value that is not disposable together with a function that cleans it up."
  - title: "MDN: AsyncDisposableStack"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AsyncDisposableStack
    kind: docs
    note: "The async container, which `await using` disposes of through its `Symbol.asyncDispose` method."
---

## When one name per resource is not enough

`using` is a declaration. It names exactly one resource and disposes of it when the block ends. That works when you know in the code what you are opening. Some resources are decided at runtime. You open a file only if a flag is set, or you loop over a list and open one connection per entry. You cannot write a `using` for each item when the count is unknown until the program runs. `DisposableStack` solves this. It is itself a `Disposable`, so you declare the stack with `using` and then add disposers to it wherever the code decides to. When the stack is disposed, everything on it is disposed, from the last added to the first.

`.use(resource)` adds a value that is already disposable, and `.defer(callback)` adds a plain function to run at cleanup:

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

Read the cleanup order from the bottom up. The `defer` callback was registered last, so it runs first, then `two` and then `one`. The stack disposes of everything added to it in reverse order, as a group, when the block of `using stack` ends. Three separate `using` declarations would give the same order, but the stack can be filled at runtime. Use `.use()` for a value that already has `[Symbol.dispose]`, and `.defer()` for cleanup that is only a function to call, such as deleting a temporary file or clearing a flag.

```quiz
id: rm-stack-order
question: "In the example, why does `deferred cleanup` print before `close two` and `close one`?"
options:
  - text: "The deferred callback was registered last, because a stack disposes in reverse order of registration"
    correct: true
  - "`.defer()` callbacks always run before `.use()` resources, because the stack keeps them in a separate list"
  - "Deferred callbacks run first, because they are scheduled on a separate microtask"
  - "The stack disposes in order of registration, because `defer` was registered first"
explain: "A `DisposableStack` disposes of everything on it in reverse order of registration. The `defer` callback was added last, so it runs first, ahead of `two` and then `one`."
```

## Handing a stack out with `.move()`

Take a factory function that acquires several resources and bundles them into one object for the caller. If a step after the first one throws, the resources acquired so far leak, because the function ends early and nothing cleans them up. The half-built state should be cleaned up on a throw and handed to the caller whole on success. `.move()` makes that possible. It moves the contents of the current stack into a new stack and returns the new one. The original stack is left empty, so its own disposal at the end of the block does nothing.

The pattern is to build onto a local `using temp` stack and to `return temp.move()` only after every step has succeeded:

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

Follow the ownership. Inside `build`, `temp` holds `db` and `cache`. Every step succeeded, so `temp.move()` moves both resources into the returned stack and empties `temp`. When `temp` is disposed on the way out of `build`, it has nothing left to close. The `using owned` of the caller now owns `db` and `cache`, and it disposes of them in reverse order, `cache` and then `db`, when its own block ends. Each resource was closed exactly once, by the code that owned it at the end. `.move()` transfers ownership safely from one function to another.

When a step throws instead, `return temp.move()` never runs, and `temp` still owns everything acquired so far:

```console runnable
$ cat > buildfail.ts <<'EOF'
function makeResource(name: string): Disposable {
  return {
    [Symbol.dispose]() {
      console.log("close " + name)
    },
  }
}

function connectCache(): Disposable {
  throw new Error("cache unreachable")
}

function build(): DisposableStack {
  using temp = new DisposableStack()
  temp.use(makeResource("db"))
  temp.use(connectCache())
  console.log("built ok, moving out")
  return temp.move()
}

try {
  using owned = build()
  console.log("using the moved stack")
} catch (e) {
  console.log("build failed: " + (e as Error).message)
}
EOF

$ node buildfail.ts
close db
build failed: cache unreachable
```

`connectCache` throws before `temp.move()`, so the error leaves `build` while `temp` still holds `db`. The `using temp` declaration disposes of the stack on the way out, which prints `close db`. Then the error reaches the `catch`, which prints `build failed: cache unreachable`. `built ok, moving out` and `using the moved stack` never print, and `db` does not leak.

```quiz
id: rm-stack-move
question: "What does `temp.move()` do?"
options:
  - text: "It moves every registered disposer into a new stack and empties `temp`, because the new stack takes over ownership and `temp` then has nothing to dispose of"
    correct: true
  - "It disposes of everything in `temp` at once, because moving a resource ends its use"
  - "It returns a shallow copy, because both stacks keep the same resources"
  - "It reverses the order of disposal, because the new stack reads the old one from the top"
explain: "`.move()` gives all the disposers of `temp` to a new stack and empties `temp`. The returned stack owns the resources, and the disposal of `temp` at the end of its block does nothing. A builder can then clean up when a step throws and transfer ownership when every step succeeds."
```

## The async stack

`DisposableStack` has an asynchronous version, `AsyncDisposableStack`, which collects `AsyncDisposable` resources and plain async callbacks. It is itself an `AsyncDisposable`, so you declare it with `await using`. Its `.use()`, `.defer()` and `.move()` methods work in the same way, and its disposal awaits each `[Symbol.asyncDispose]()` in turn, in reverse order. Use it when the resources that you collect at runtime need asynchronous cleanup:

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

The code has the same shape as the synchronous stack, with `await using` and `[Symbol.asyncDispose]`. `b` closes before `a`, and `done` prints only after both closes. With the two stacks and the two declarations, you can manage resources that are fixed in the code or decided at runtime, synchronous or asynchronous, and the cleanup always runs in a known reverse order.

```mistakes
- **Using a `DisposableStack` when a plain `using` would do.** If the code fixes what you open, one `using` per resource is clearer. The stack is for resources that are decided at runtime or opened in a loop.
- **Returning the stack without `.move()`.** Returning `temp` directly still disposes of it as the function ends, so everything closes before the caller can use it. The caller receives a stack whose `disposed` property is already `true`. `return temp.move()` transfers ownership instead.
- **Adding async resources to a plain `DisposableStack`.** `.use()` needs a `[Symbol.dispose]()` method. A value with only `[Symbol.asyncDispose]()` gives `TS2741` from the compiler, and Node throws `TypeError: Symbol(Symbol.dispose) is not a function` at the call to `.use()`. Use `AsyncDisposableStack` with `await using`.
- **Forgetting that `.defer()` exists.** Not every cleanup is an object with `[Symbol.dispose]`. For a one-line cleanup, such as deleting a temporary file or clearing a flag, `.defer(() => ...)` is the direct way.
```

## Practice

```task
id: rm-stack-loop
title: Collect a runtime number of resources
goal: |
  Work in `~/lab/resource-management/stack`. Write `loop.ts` with two parts, in this order:

  - A function `acquire(name: string): Disposable` that prints `open` and the name when it is called, and returns an object whose disposer prints `close` and the name.
  - A bare `{ ... }` block that declares `using stack = new DisposableStack()`, loops over `["x", "y", "z"]` with a call to `stack.use(acquire(name))` for each name, and then prints `working`.

  Disposal runs in reverse order, so the output of `node loop.ts` must be exactly:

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
  - 'Push each resource with `stack.use(acquire(name))` inside a `for (const name of [...])` loop.'
  - 'Reverse order means that the last one opened, `z`, closes first.'
checks:
  - name: It collects the resources and disposes of them in reverse order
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
  function acquire(name: string): Disposable {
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
      stack.use(acquire(name))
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
  Work in `~/lab/resource-management/stack`. Write `factory.ts` with three parts, in this order:

  - A function `part(name: string): Disposable` that returns an object whose disposer prints `close` and the name.
  - A function `assemble(): DisposableStack` that declares `using temp = new DisposableStack()`, adds `part("primary")` and then `part("secondary")`, prints `assembled` and returns `temp.move()`.
  - A bare `{ ... }` block that declares `using product = assemble()` and prints `using product`.

  The resources must close when the block of the caller ends, not when `assemble` returns, and `.move()` makes sure of that. The output of `node factory.ts` must be exactly:

  ```
  assembled
  using product
  close secondary
  close primary
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/stack
hints:
  - 'Return `temp.move()`, not `temp`. Returning `temp` directly would close both parts before the caller runs.'
  - 'The caller disposes in reverse order, so `secondary` closes before `primary`.'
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
