---
id: the-disposable-interface
title: "The Disposable interface"
summary: "A resource that needs cleanup — a file, a socket, a timer, a lock — should say how to clean itself up, and the language now has a standard place to put that: a method under the well-known symbol `Symbol.dispose`. Any object with a `[Symbol.dispose]()` method is a `Disposable`, and that one method is the whole interface the rest of this module builds on. This lesson implements it by hand, calls it explicitly, and sorts out the one setup wrinkle — the `Disposable` type lives in a modern `lib`, so a bare compiler needs telling."
minutes: 24
objectives:
  - "Explain what makes an object a `Disposable`"
  - "Implement a `[Symbol.dispose]()` method on a class"
  - "Call a disposer explicitly and see it run"
  - "Add `esnext` to `lib` so the compiler knows the `Disposable` type"
  - "Recognise `TS2741` when a value is missing its disposer"
sources:
  - title: "TypeScript 5.2 release notes: using declarations and explicit resource management"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html
  - title: "MDN: Symbol.dispose"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/dispose
  - title: "TC39: Explicit Resource Management proposal"
    url: https://github.com/tc39/proposal-explicit-resource-management
resources:
  - title: "MDN: Symbol (well-known symbols)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol#well-known_symbols
    kind: docs
    note: "The family `Symbol.dispose` belongs to — static symbols the language reads off your objects. The module on symbols covers the rest; here only the dispose pair matters."
  - title: "tsconfig reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
    kind: reference
    note: "Why `--lib esnext` is needed for the `Disposable` and `AsyncDisposable` types: they were added to the standard library definitions, and the default `lib` for a bare compile predates them."
---

## A standard method for cleanup

Every non-trivial program holds resources that must be released: an open file handle, a network socket, a database connection, a timer, a mutex. Forget to release one and you leak it. JavaScript's answer, standardised in the explicit resource-management feature, is a single agreed-upon method name. An object is **disposable** if it has a method stored under the well-known symbol `Symbol.dispose`. That method does the cleanup, and it takes no arguments and returns nothing.

Put the method on a class and you have a resource that knows how to close itself:

```console runnable
$ mkdir -p ~/lab/resource-management/disposable

$ cd ~/lab/resource-management/disposable

$ cat > timer.ts <<'EOF'
class Timer {
  label: string
  constructor(label: string) {
    this.label = label
    console.log("start " + label)
  }
  [Symbol.dispose]() {
    console.log("stop " + this.label)
  }
}

const t = new Timer("build")
console.log("working")
t[Symbol.dispose]()
EOF

$ node timer.ts
start build
working
stop build
```

Nothing magic has happened yet. `[Symbol.dispose]` is an ordinary method with an unusual key — a computed property name, exactly like the `[Symbol.iterator]` methods from the iterators module. We called it by hand, `t[Symbol.dispose]()`, and it ran. The payoff comes in the next lesson, where the `using` keyword calls this method *for* you at the end of a block. But the contract starts here: a disposer is just a `[Symbol.dispose]()` method, and any object that has one is a `Disposable`.

```quiz
id: rm-disp-what
question: "What makes an object a `Disposable`?"
options:
  - text: "It has a method stored under the `Symbol.dispose` key"
    correct: true
  - "It is created with the `using` keyword"
  - "It extends a built-in `Disposable` base class"
  - "It has a method literally named `dispose`"
explain: "`Disposable` is a structural contract: any object with a `[Symbol.dispose]()` method satisfies it. There is no base class to extend, and the method's key is the symbol `Symbol.dispose`, not the string `\"dispose\"`."
```

## The type lives in a modern lib

There is one setup detail to clear before the compiler will play along. The `Disposable` type and the `Symbol.dispose` symbol were added to TypeScript's standard library definitions for the `esnext` target. A bare compile, with no `tsconfig.json` and no `--lib` flag, uses an older default library that predates them — so it does not know `Symbol.dispose` exists:

```console runnable
$ cat > bare.ts <<'EOF'
class Timer {
  [Symbol.dispose]() {
    console.log("stop")
  }
}
EOF

$ tsc --noEmit bare.ts
bare.ts(2,11): error TS2550: Property 'dispose' does not exist on type 'SymbolConstructor'. Do you need to change your target library? Try changing the 'lib' compiler option to 'esnext' or later.
```

`TS2550` is the compiler telling you exactly what to do: widen the `lib`. At the command line that is `--lib esnext`, and because our files also call `console.log`, we add `dom` to supply the `console` type (a `tsconfig.json` with `"lib": ["ESNext", "DOM"]` does the same thing permanently). With the flag, the same code type-checks — and the compiler confirms it understands the `Disposable` type by emitting it into a declaration file:

```console runnable
$ cat > port.ts <<'EOF'
function openPort(n: number): Disposable {
  console.log("listening on " + n)
  return {
    [Symbol.dispose]() {
      console.log("closing " + n)
    },
  }
}

export const port = openPort(8080)
EOF

$ tsc --lib esnext,dom --declaration --emitDeclarationOnly port.ts

$ cat port.d.ts
export declare const port: Disposable;
```

Two things to notice. First, `openPort` returns a plain **object literal** with a `[Symbol.dispose]` method — no class needed. A `Disposable` is structural, so any shape with the right method qualifies. Second, the running code never printed, because `--emitDeclarationOnly` only writes types; we asked for the `.d.ts`, and it typed `port` as `Disposable`, proving the compiler recognised the contract.

The `node` command does not need any of this. Node v22+ ships `Symbol.dispose` as a real runtime symbol, so the earlier `timer.ts` ran without a flag — stripping the types and executing the plain JavaScript underneath. The `--lib` flag is only for the *type* layer. From here on, type-checking commands in this module carry `--lib esnext,dom`; `node` commands never do.

## When a value is not disposable

Because `Disposable` is a structural type, the compiler can catch a value that is missing its disposer before you ever try to clean it up. Hand it an object with no `[Symbol.dispose]` and it refuses:

```console runnable
$ cat > wrong.ts <<'EOF'
const plain = { name: "not disposable" }
const d: Disposable = plain
EOF

$ tsc --lib esnext,dom --noEmit wrong.ts
wrong.ts(2,13): error TS2741: Property '[Symbol.dispose]' is missing in type '{ name: string; }' but required in type 'Disposable'.
```

`TS2741` names the missing member precisely: `[Symbol.dispose]`. This is the same error you would get from any missing-property mismatch, and it is the compiler's half of the contract — it will not let you treat something as a managed resource unless it actually knows how to dispose itself. The runtime's half comes next: the `using` keyword, which calls `[Symbol.dispose]()` for you.

```quiz
id: rm-disp-lib
question: "A bare `tsc --noEmit` on a file using `Symbol.dispose` fails with `TS2550`. What is the fix?"
options:
  - text: "Add a modern `lib`, e.g. `--lib esnext` (plus `dom` for `console`)"
    correct: true
  - "Install `@types/dispose` from npm"
  - "Rename the method to a plain `dispose()`"
  - "There is no fix; `Symbol.dispose` cannot be type-checked"
explain: "`Symbol.dispose` and the `Disposable` type live in the `esnext` library definitions. A bare compile uses an older default `lib`; widening it with `--lib esnext` (or `\"lib\": [\"ESNext\"]` in tsconfig) makes the compiler aware of them. `node` runs the code regardless, because the flag only affects type-checking."
```

```mistakes
- **Writing `dispose()` instead of `[Symbol.dispose]()`.** A plain method named `dispose` is not the interface; the `using` keyword looks for the symbol-keyed method. The key must be `[Symbol.dispose]`.
- **Expecting a bare `tsc` to know `Disposable`.** Without `esnext` in `lib` you get `TS2550`/`TS2304`. Add `--lib esnext` (and `dom` for `console`), or set `lib` in `tsconfig.json`.
- **Thinking you need a base class.** `Disposable` is structural. Any object — class instance or plain literal — with a `[Symbol.dispose]()` method is a `Disposable`.
- **Assuming `node` needs the lib flag.** The runtime already has `Symbol.dispose`. `--lib` only affects the compiler's type layer, never execution.
```

## Practice

```task
id: rm-disp-build
title: Implement a disposable resource
goal: |
  Work in `~/lab/resource-management/disposable`. Write `conn.ts` with a class `Connection` that takes an `id: number` in its constructor, prints `open <id>` when constructed, and has a `[Symbol.dispose]()` method that prints `close <id>`. Create a `Connection` with id `7`, print `querying`, then call its disposer explicitly.

  The output must be exactly:

  ```
  open 7
  querying
  close 7
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/disposable
hints:
  - 'The disposer method key is the computed name `[Symbol.dispose]`, not a plain `dispose`.'
  - 'Set `this.id = id` in the constructor and print `"open " + id`.'
  - 'Call it by hand with `c[Symbol.dispose]()`.'
checks:
  - name: Running it prints the open, work and close lines in order
    run: cd /home/learner/lab/resource-management/disposable && node conn.ts
    expect: |
      open 7
      querying
      close 7
solution: |
  cd ~/lab/resource-management/disposable
  cat > conn.ts <<'EOF'
  class Connection {
    id: number
    constructor(id: number) {
      this.id = id
      console.log("open " + id)
    }
    [Symbol.dispose]() {
      console.log("close " + this.id)
    }
  }

  const c = new Connection(7)
  console.log("querying")
  c[Symbol.dispose]()
  EOF
  node conn.ts
```

```task
id: rm-disp-lib-fix
title: Give the compiler the right lib
goal: |
  Still in `~/lab/resource-management/disposable`, write `guard.ts` that declares `const d: Disposable` assigned an object literal with a `[Symbol.dispose]()` method (the method can just `console.log("disposed")`). Type-check it with the right `lib` so it passes cleanly.

  Running `tsc --lib esnext,dom --noEmit guard.ts` must produce no output and exit 0 — proof the compiler recognises the `Disposable` type.
setup: |
  mkdir -p /home/learner/lab/resource-management/disposable
hints:
  - 'The value needs a `[Symbol.dispose]()` method to satisfy `Disposable`.'
  - 'A bare `tsc` fails with `TS2550`; add `--lib esnext,dom`.'
  - 'A clean type-check prints nothing; add `&& echo ok` to see success.'
checks:
  - name: It type-checks cleanly with the esnext lib
    run: cd /home/learner/lab/resource-management/disposable && tsc --lib esnext,dom --noEmit guard.ts && echo ok
    expect: ok
  - name: The value is typed Disposable with a symbol-keyed disposer
    run: cd /home/learner/lab/resource-management/disposable && grep -qE 'Disposable' guard.ts && grep -qE 'Symbol.dispose' guard.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/resource-management/disposable
  cat > guard.ts <<'EOF'
  const d: Disposable = {
    [Symbol.dispose]() {
      console.log("disposed")
    },
  }
  EOF
  tsc --lib esnext,dom --noEmit guard.ts && echo ok
```
