---
id: async-disposal
title: "Async disposal"
summary: "Some resources take time to close. A database connection writes out pending data before it closes, a buffered stream writes out what it holds, and a file syncs to disk. For those resources the feature has an asynchronous half, a `[Symbol.asyncDispose]()` method and an `await using` declaration that awaits the disposer as the block ends. This lesson writes an async-disposable resource and watches `await using` wait for its cleanup to finish. It also shows which disposer each declaration calls, and that `await using` works only where `await` does."
minutes: 25
objectives:
  - "Implement `[Symbol.asyncDispose]()` for a resource that cleans up asynchronously"
  - "Declare it with `await using` and see disposal awaited when the block ends"
  - "Confirm that async disposal also runs in reverse order"
  - "Read the `AsyncDisposable` type"
  - "Know which disposer `using` and `await using` each call"
  - "Know that `await using` needs an async function or the top level of a module, or it gives `TS2852`"
sources:
  - title: "TypeScript 5.2 Release Notes (Using Declarations)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: await using"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/await_using
resources:
  - title: "TC39: Explicit Resource Management Proposal (await using Declarations)"
    url: https://github.com/tc39/proposal-explicit-resource-management#await-using-declarations
    kind: reference
    note: "The rules of the proposal for `await using`. It awaits the `Symbol.asyncDispose` method and falls back to `Symbol.dispose` when only the synchronous one exists."
  - title: "MDN: Symbol.asyncDispose"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/asyncDispose
    kind: docs
    note: "The symbol that keys an async disposer. A value with a method under this symbol is an `AsyncDisposable`, which `await using` consumes."
---

## Cleanup that takes time

A synchronous disposer works for a timer or a lock, but many resources need to do work to close. A database connection writes out pending data, a buffered stream writes out what it holds, and a file handle syncs its data to disk. That work is asynchronous, so the feature repeats the last two lessons on the async side. The method goes under `Symbol.asyncDispose` and returns a promise. The declaration is `await using`, which awaits that promise as the block ends:

```console runnable
$ mkdir -p ~/lab/resource-management/async

$ cd ~/lab/resource-management/async

$ cat > db.ts <<'EOF'
class DbConnection {
  constructor() {
    console.log("connected")
  }
  async [Symbol.asyncDispose]() {
    await new Promise((r) => setTimeout(r, 10))
    console.log("flushed and disconnected")
  }
}

async function query() {
  await using db = new DbConnection()
  console.log("running query")
}

query().then(() => console.log("next task"))
EOF

$ node db.ts
connected
running query
flushed and disconnected
next task
```

The order of the lines shows what happened. `flushed and disconnected` prints before `next task`, even though the disposer waited 10 ms. `await using` did not start the cleanup and move on. It paused the function at the closing brace until the promise from `[Symbol.asyncDispose]()` resolved, and only then did the promise of `query()` settle. The cleanup finishes before anything that waits on `query()` runs, which matters when the next task needs the connection to be closed.

```quiz
id: rm-async-await
question: "What does `await using db = ...` do at the end of its block that plain `using` does not?"
options:
  - text: "It awaits the promise from `[Symbol.asyncDispose]()` before the program leaves the block, because the declaration contains an `await`"
    correct: true
  - "It disposes of the resource on a background thread, because async work runs outside the main thread"
  - "It retries disposal until it succeeds, because async cleanup can fail"
  - "Nothing different, because `await using` is another name for `using`"
explain: "`await using` calls `[Symbol.asyncDispose]()` and awaits the promise that it returns as the block ends, so the cleanup finishes before the async function continues or settles. Plain `using` calls the synchronous `[Symbol.dispose]()` and does not await."
```

## Reverse order and the `AsyncDisposable` type

The order works in the same way. Two `await using` resources in a block are disposed from the last to the first, and each disposer is awaited in turn:

```console runnable
$ cat > two.ts <<'EOF'
class Conn {
  name: string
  constructor(name: string) {
    this.name = name
    console.log("open " + name)
  }
  async [Symbol.asyncDispose]() {
    await new Promise((r) => setTimeout(r, 5))
    console.log("flush+close " + this.name)
  }
}

async function main() {
  await using a = new Conn("a")
  await using b = new Conn("b")
  console.log("work")
}

main().then(() => console.log("done"))
EOF

$ node two.ts
open a
open b
work
flush+close b
flush+close a
done
```

`b` closes before `a`, in the same reverse order as the synchronous case, and each close is awaited before the next one begins. The type for such a value is `AsyncDisposable`, an object with a `[Symbol.asyncDispose]()` method. It is the async version of `Disposable`:

```console runnable
$ cat > stream.ts <<'EOF'
function openStream(name: string): AsyncDisposable {
  return {
    async [Symbol.asyncDispose]() {
      console.log("closed " + name)
    },
  }
}

export const s = openStream("log")
EOF

$ tsc --lib esnext,dom --declaration --emitDeclarationOnly stream.ts

$ cat stream.d.ts
export declare const s: AsyncDisposable;
```

The declaration types `s` as `AsyncDisposable`, so the compiler knows the type from the `esnext` library.

A value can have both methods. `await using` calls `[Symbol.asyncDispose]` when it exists and falls back to `[Symbol.dispose]` when it does not. Plain `using` calls only `[Symbol.dispose]`. A value with both methods works with either declaration, but a value with only the async method fails under plain `using`:

```console runnable
$ cat > asynconly.ts <<'EOF'
const asyncOnly = {
  async [Symbol.asyncDispose]() {
    console.log("async only")
  },
}

{
  using d = asyncOnly
}
EOF

$ tsc --lib esnext,dom --noEmit asynconly.ts
asynconly.ts(8,13): error TS2741: Property '[Symbol.dispose]' is missing in type '{ [Symbol.asyncDispose](): Promise<void>; }' but required in type 'Disposable'.
```

The position `(8,13)` points at `asyncOnly`, the initializer. Plain `using` needs a `Disposable`, and the object has only `[Symbol.asyncDispose]`. Run with `node`, the same file throws `TypeError: Symbol(Symbol.dispose) is not a function` at that line. Declare the resource with `await using` instead.

## `await using` needs an async context

`await using` contains an `await`, so it follows the same rule as any other `await`. It is allowed only inside an `async` function or at the top level of a module. Put it in a plain synchronous function and the compiler stops you:

```console runnable
$ cat > sync.ts <<'EOF'
function sync() {
  await using s = {
    async [Symbol.asyncDispose]() {},
  }
}
EOF

$ tsc --lib esnext,dom --noEmit sync.ts
sync.ts(2,3): error TS2852: 'await using' statements are only allowed within async functions and at the top levels of modules.
```

The position `(2,3)` points at `await` at the start of the declaration. `TS2852` names both places where `await using` is allowed. A synchronous function cannot wait for async cleanup, so make the function `async`. A resource whose cleanup is asynchronous usually does asynchronous work anyway, so its callers are often `async` already.

```quiz
id: rm-async-where
question: "Where can an `await using` declaration appear?"
options:
  - text: "Inside an `async` function or at the top level of a module, because the declaration performs an `await`"
    correct: true
  - "Anywhere that a `using` can appear, because the two declarations follow the same scope rules"
  - "Only at the top level of a module, because a function cannot wait for its own cleanup"
  - "Only inside a `try` block, because async cleanup can throw"
explain: "`await using` performs an `await`, so it follows the same rule as any `await`. It belongs in the body of an async function or at the top level of a module. A synchronous function gives `TS2852`."
```

```mistakes
- **Using plain `using` on a resource whose cleanup is async.** `using` calls only the synchronous `[Symbol.dispose]()` and does not await. With only `[Symbol.asyncDispose]()`, the compiler reports `TS2741` and Node throws a `TypeError`. Declare the resource with `await using`.
- **Expecting `await using` to work in a synchronous function.** It gives `TS2852`. Make the function `async`.
- **Forgetting that disposal is awaited in order.** Each `await using` disposer is awaited before the one declared above it runs, so a slow disposer delays the resources declared before it.
- **Assuming `node` needs a flag for `await using`.** Node 24, which the lab runs, supports it without a flag. Only the type check needs `--lib esnext,dom`.
```

## Practice

```task
id: rm-async-build
title: Await an async disposer
goal: |
  Work in `~/lab/resource-management/async`. Write `writer.ts` with three parts, in this order:

  - A class `Writer` whose constructor prints `open`, with an `async [Symbol.asyncDispose]()` method that awaits a short timeout and then prints `flushed`.
  - An `async function run()` that declares `await using w = new Writer()` and prints `writing`.
  - A call to `run()` with a `.then()` callback that prints `after`.

  The output of `node writer.ts` must be exactly:

  ```
  open
  writing
  flushed
  after
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/async
hints:
  - 'The disposer is `async [Symbol.asyncDispose]()`, and it can `await` a `new Promise((r) => setTimeout(r, 10))`.'
  - 'Declare the resource with `await using`, inside an `async` function.'
  - '`flushed` must print before `after`, which shows that the disposal was awaited.'
checks:
  - name: Disposal is awaited before the next task
    run: cd /home/learner/lab/resource-management/async && node writer.ts
    expect: |
      open
      writing
      flushed
      after
solution: |
  cd ~/lab/resource-management/async
  cat > writer.ts <<'EOF'
  class Writer {
    constructor() {
      console.log("open")
    }
    async [Symbol.asyncDispose]() {
      await new Promise((r) => setTimeout(r, 10))
      console.log("flushed")
    }
  }

  async function run() {
    await using w = new Writer()
    console.log("writing")
  }

  run().then(() => console.log("after"))
  EOF
  node writer.ts
```

```task
id: rm-async-type
title: Type an async-disposable
goal: |
  Work in `~/lab/resource-management/async`. Write `sub.ts` with a function `subscribe()` whose return type is written as `AsyncDisposable`. It returns an object literal with an `async [Symbol.asyncDispose]()` method that prints `unsubscribed` with `console.log`.

  The check runs `tsc --lib esnext,dom --noEmit sub.ts`, which must report no errors. A second check looks for `AsyncDisposable` and `Symbol.asyncDispose` in `sub.ts`.
setup: |
  mkdir -p /home/learner/lab/resource-management/async
hints:
  - 'Annotate the return type as `AsyncDisposable`.'
  - 'The object needs an `async [Symbol.asyncDispose]()` method.'
  - 'Remember the `--lib esnext,dom` flag, or you get `TS2550`.'
checks:
  - name: It type-checks as an AsyncDisposable
    run: cd /home/learner/lab/resource-management/async && tsc --lib esnext,dom --noEmit sub.ts && echo ok
    expect: ok
  - name: The return type is AsyncDisposable with an async disposer
    run: cd /home/learner/lab/resource-management/async && grep -qE 'AsyncDisposable' sub.ts && grep -qE 'Symbol.asyncDispose' sub.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/resource-management/async
  cat > sub.ts <<'EOF'
  function subscribe(): AsyncDisposable {
    return {
      async [Symbol.asyncDispose]() {
        console.log("unsubscribed")
      },
    }
  }
  EOF
  tsc --lib esnext,dom --noEmit sub.ts && echo ok
```
