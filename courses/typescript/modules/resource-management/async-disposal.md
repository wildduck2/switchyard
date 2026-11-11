---
id: async-disposal
title: "Async disposal"
summary: "Some resources cannot be torn down instantly — a database connection flushes before it closes, a stream drains, a file syncs to disk. For those, the feature's asynchronous half: a `[Symbol.asyncDispose]()` method and an `await using` declaration that awaits the disposer as the block exits. This lesson writes an async-disposable resource, watches `await using` wait for its cleanup to finish, and meets the two rules the compiler enforces — `await using` lives only in async contexts, and its disposer settles before the block moves on."
minutes: 25
objectives:
  - "Implement `[Symbol.asyncDispose]()` for a resource that cleans up asynchronously"
  - "Declare it with `await using` and see disposal awaited at block exit"
  - "Confirm async disposal is also LIFO"
  - "Read the `AsyncDisposable` type"
  - "Know that `await using` needs an async function or a module top level (`TS2852`)"
sources:
  - title: "TypeScript 5.2 release notes: await using"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: await using"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/await_using
resources:
  - title: "TC39: Explicit Resource Management — async"
    url: https://github.com/tc39/proposal-explicit-resource-management#await-using-declarations
    kind: reference
    note: "The proposal's rules for `await using`: it awaits the `Symbol.asyncDispose` method, falling back to `Symbol.dispose` if only the synchronous one exists."
  - title: "MDN: AsyncDisposable"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/asyncDispose
    kind: docs
    note: "The async counterpart of `Disposable`: an object with a `Symbol.asyncDispose` method, consumed by `await using`."
---

## Cleanup that takes time

A synchronous disposer is fine for a timer or a lock, but many real resources need to *do work* to close: a database connection flushes pending writes, a buffered stream drains, a handle fsyncs. That work is asynchronous, so the feature mirrors everything from the last two lessons on the async side. The method goes under `Symbol.asyncDispose` and returns a promise; the declaration is `await using`, which **awaits** that promise as the block exits:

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

The ordering is the proof. `flushed and disconnected` prints *before* `next task`, even though the disposer waited 10ms. `await using` did not just schedule the cleanup and move on — it suspended the function at the closing brace until `[Symbol.asyncDispose]()` resolved, and only then let `query()`'s own promise settle. Asynchronous cleanup is finished before anything downstream runs, which is the guarantee you want when the next task depends on this connection being truly closed.

```quiz
id: rm-async-await
question: "What does `await using db = ...` do at the end of its block that plain `using` does not?"
options:
  - text: "It awaits the resource's `[Symbol.asyncDispose]()` promise before control leaves the block"
    correct: true
  - "It disposes the resource on a background thread"
  - "It retries disposal until it succeeds"
  - "Nothing different; `await using` is a synonym for `using`"
explain: "`await using` calls `[Symbol.asyncDispose]()` and awaits the returned promise as the block exits, so asynchronous cleanup completes before the surrounding async function resumes or settles. Plain `using` calls the synchronous `[Symbol.dispose]()` and does not await."
```

## Still LIFO, and the AsyncDisposable type

Everything about ordering carries over. Two `await using` resources in a block are disposed last-first, each disposer awaited in turn:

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

`b` closes before `a`, same reverse order as the synchronous case, and each close is awaited before the next begins. The type that describes such a value is `AsyncDisposable` — an object with a `[Symbol.asyncDispose]()` method, the async twin of `Disposable`:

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

A value can implement both `[Symbol.dispose]` and `[Symbol.asyncDispose]`; `await using` prefers the async one and falls back to the sync one if that is all it finds, so an async-aware resource still cleans up correctly under plain `using` in a synchronous block.

## await using needs an async context

`await using` contains an `await`, so it obeys the same rule as any other `await`: it is only legal where awaiting is — inside an `async` function, or at the top level of a module. Put it in a plain synchronous function and the compiler stops you:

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

`TS2852` names both legal homes. If you need async cleanup from a synchronous function, you cannot — make the function `async`, which is almost always what you wanted, since a resource that disposes asynchronously was doing asynchronous work to begin with.

```quiz
id: rm-async-where
question: "Where can an `await using` declaration appear?"
options:
  - text: "Inside an `async` function, or at the top level of a module"
    correct: true
  - "Anywhere a `using` can appear"
  - "Only at the top level of a module, never in a function"
  - "Only inside a `try` block"
explain: "`await using` performs an `await`, so it is bound by the same rule as any `await`: an async function body or a module's top level. A synchronous function gives `TS2852`."
```

```mistakes
- **Using plain `using` on a resource whose cleanup is async.** `using` calls the synchronous `[Symbol.dispose]()` and does not await. If the real work is async, give it `[Symbol.asyncDispose]()` and declare it with `await using`.
- **Expecting `await using` to work in a sync function.** It is `TS2852`. Make the function `async`.
- **Forgetting disposal is still awaited in order.** Each `await using` disposer is awaited before the next (reverse) one runs, so a slow disposer delays the ones declared before it.
- **Assuming `node` needs a flag for `await using`.** It runs as-is on Node v22+. Only the type-check needs `--lib esnext,dom`.
```

## Practice

```task
id: rm-async-build
title: Await an async disposer
goal: |
  Work in `~/lab/resource-management/async`. Write `writer.ts` with a class `Writer` that prints `open` in its constructor and has an `async [Symbol.asyncDispose]()` that awaits a short timeout and then prints `flushed`. In an `async function run()`, declare `await using w = new Writer()` and print `writing`. Call `run()` and, on its `.then()`, print `after`.

  The output must be exactly:

  ```
  open
  writing
  flushed
  after
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/async
hints:
  - 'The disposer is `async [Symbol.asyncDispose]()` and should `await` a `new Promise((r) => setTimeout(r, 10))`.'
  - 'Declare the resource with `await using`, inside an `async` function.'
  - '`flushed` must print before `after`, which proves the disposal was awaited.'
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
  Still in `~/lab/resource-management/async`, write `sub.ts` with a function `subscribe()` that returns an `AsyncDisposable` — an object literal with an `async [Symbol.asyncDispose]()` method (it can just `console.log("unsubscribed")`). Type the return as `AsyncDisposable` explicitly.

  Type-check it with `tsc --lib esnext,dom --noEmit sub.ts`; it must pass cleanly (no output, exit 0).
setup: |
  mkdir -p /home/learner/lab/resource-management/async
hints:
  - 'Annotate the return type as `AsyncDisposable`.'
  - 'The object needs an `async [Symbol.asyncDispose]()` method.'
  - 'Remember the `--lib esnext,dom` flag, or you get `TS2550`.'
checks:
  - name: It type-checks cleanly as an AsyncDisposable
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
