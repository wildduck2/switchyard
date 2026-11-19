---
id: the-disposable-interface
title: "The Disposable interface"
summary: "A resource that needs cleanup, such as a file, a socket, a timer or a lock, should say how to clean itself up. The language now has a standard place for that, a method under the built-in symbol `Symbol.dispose`. Any object with a `[Symbol.dispose]()` method is a `Disposable`, and the rest of this module builds on that one method. This lesson implements it by hand and calls it directly. It also handles one setup step. The `Disposable` type lives in a newer `lib`, so a bare compile needs the `--lib` flag."
minutes: 24
objectives:
  - "Explain what makes an object a `Disposable`"
  - "Implement a `[Symbol.dispose]()` method on a class"
  - "Call a disposer directly and see it run"
  - "Add `esnext` to `lib` so the compiler knows the `Disposable` type"
  - "Recognize `TS2741` when a value is missing its disposer"
sources:
  - title: "TypeScript 5.2 Release Notes (Using Declarations and Explicit Resource Management)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-2.html#using-declarations-and-explicit-resource-management
  - title: "MDN: Symbol.dispose"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/dispose
  - title: "TC39: Explicit Resource Management Proposal"
    url: https://github.com/tc39/proposal-explicit-resource-management
resources:
  - title: "MDN: Symbol (Well-Known Symbols)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol#well-known_symbols
    kind: docs
    note: "The group of built-in symbols that `Symbol.dispose` belongs to. The language looks these symbols up on your objects, and this module needs only `Symbol.dispose` and `Symbol.asyncDispose`."
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
    kind: reference
    note: "The `lib` option and the library files that it accepts. A bare compile uses a default `lib` without the `Disposable` and `AsyncDisposable` types, so this module adds `esnext`, which includes them."
---

## A standard method for cleanup

Most programs hold resources that must be released, such as an open file handle, a network socket, a database connection, a timer or a lock. Forget to release one and it leaks. The explicit resource management feature of JavaScript gives cleanup one agreed method name. An object is *disposable* if it has a method stored under the built-in symbol `Symbol.dispose`. That method does the cleanup, takes no arguments and returns nothing.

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

So far `[Symbol.dispose]` is an ordinary method with an unusual key. It is a computed property name, like the `[Symbol.iterator]` methods that [[iterators-and-generators]] covers. The program called it by hand with `t[Symbol.dispose]()`, and it ran. In the using-declarations lesson, the `using` keyword calls this method for you at the end of a block. The contract starts here. A disposer is a `[Symbol.dispose]()` method, and any object that has one is a `Disposable`.

```quiz
id: rm-disp-what
question: "What makes an object a `Disposable`?"
options:
  - text: "It has a method stored under the `Symbol.dispose` key, because `Disposable` is a structural type with that one method"
    correct: true
  - "It is created with the `using` keyword, because `using` marks an object as disposable"
  - "It extends a built-in `Disposable` base class, because the cleanup method is inherited from it"
  - "It has a method named `dispose`, because the compiler matches the method by its name"
explain: "`Disposable` is a structural contract, so any object with a `[Symbol.dispose]()` method satisfies it. There is no base class to extend, and the key of the method is the symbol `Symbol.dispose`, not the string `\"dispose\"`."
```

## The type lives in a modern lib

The compiler needs one setup step first. The `Disposable` type and the `Symbol.dispose` symbol are declared in the `esnext` library definitions of TypeScript. A bare compile, with no `tsconfig.json` and no `--lib` flag, uses an older default library without them, so it does not know that `Symbol.dispose` exists:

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

The position `(2,11)` points at `dispose` in `Symbol.dispose`. `TS2550` says what to do, which is to change the `lib` option to include `esnext`. At the command line that is `--lib esnext`. The files in this module also call `console.log`, and `--lib esnext` alone does not declare `console`, so the flag adds `dom` as well. Without `dom`, each `console.log` gives `TS2584: Cannot find name 'console'`. A `tsconfig.json` with `"lib": ["ESNext", "DOM"]` sets the same thing for every compile. With the flag, the same code type-checks, and a declaration file shows that the compiler knows the `Disposable` type:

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

`openPort` returns a plain object literal with a `[Symbol.dispose]` method, and no class is needed. `Disposable` is a structural type, so any object with the right method matches it. `tsc` printed nothing and wrote only `port.d.ts`, because `--emitDeclarationOnly` writes declarations and no JavaScript. The declaration types `port` as `Disposable`, so the compiler knows the type.

The `node` command does not need any of this. Node 24, which the lab runs, has `Symbol.dispose` as a real symbol at runtime, so the earlier `timer.ts` ran without a flag. Node removed the types and ran the JavaScript that remained. The `--lib` flag affects only type checking. From here on, the `tsc` commands in this module use `--lib esnext,dom`, and the `node` commands do not.

## When a value is not disposable

Because `Disposable` is a structural type, the compiler can catch a value that is missing its disposer before you try to clean it up. Give it an object with no `[Symbol.dispose]` and it refuses:

```console runnable
$ cat > wrong.ts <<'EOF'
const plain = { name: "not disposable" }
const d: Disposable = plain
EOF

$ tsc --lib esnext,dom --noEmit wrong.ts
wrong.ts(2,7): error TS2741: Property '[Symbol.dispose]' is missing in type '{ name: string; }' but required in type 'Disposable'.
```

The position `(2,7)` points at `d`, the variable that receives the value. `TS2741` names the missing member, `[Symbol.dispose]`. It is the same error that any missing property gives. The compiler does not let you treat a value as a resource unless the value can dispose of itself. The using-declarations lesson covers the runtime side, the `using` keyword, which calls `[Symbol.dispose]()` for you.

```quiz
id: rm-disp-lib
question: "A bare `tsc --noEmit` on a file that uses `Symbol.dispose` fails with `TS2550`. What is the fix?"
options:
  - text: "Add `esnext` to the `lib` option, such as `--lib esnext,dom`, because the `esnext` library declares `Symbol.dispose`"
    correct: true
  - "Install `@types/dispose` from npm, because the type comes from a separate package"
  - "Rename the method to a plain `dispose()`, because the compiler cannot check symbol keys"
  - "There is no fix, because `Symbol.dispose` cannot be type-checked"
explain: "`Symbol.dispose` and the `Disposable` type live in the `esnext` library definitions. A bare compile uses an older default `lib`, and `--lib esnext`, or `\"lib\": [\"ESNext\"]` in a tsconfig, adds them. The files here also need `dom` for `console`. `node` runs the code either way, because the flag affects only type checking."
```

```mistakes
- **Writing `dispose()` instead of `[Symbol.dispose]()`.** A plain method named `dispose` does not satisfy the interface, because the `using` keyword looks for the method keyed by the symbol. The key must be `[Symbol.dispose]`.
- **Expecting a bare `tsc` to know `Disposable`.** Without `esnext` in `lib`, `Symbol.dispose` gives `TS2550` and the name `Disposable` gives `TS2304: Cannot find name 'Disposable'`. Add `--lib esnext,dom`, or set `lib` in `tsconfig.json`.
- **Thinking you need a base class.** `Disposable` is structural. Any object with a `[Symbol.dispose]()` method is a `Disposable`, whether it is a class instance or a plain literal.
- **Assuming `node` needs the lib flag.** The runtime already has `Symbol.dispose`. `--lib` affects only type checking, never how the code runs.
```

## Practice

```task
id: rm-disp-build
title: Implement a disposable resource
goal: |
  Work in `~/lab/resource-management/disposable`. Write `conn.ts` with four parts, in this order:

  - A class `Connection` whose constructor takes an `id: number`, stores it and prints `open` and the id, with a `[Symbol.dispose]()` method that prints `close` and the id.
  - A `Connection` with id `7`.
  - A `console.log` that prints `querying`.
  - A direct call to the disposer of that connection.

  The output of `node conn.ts` must be exactly:

  ```
  open 7
  querying
  close 7
  ```
setup: |
  mkdir -p /home/learner/lab/resource-management/disposable
hints:
  - 'The key of the disposer is the computed name `[Symbol.dispose]`, not a plain `dispose`.'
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
  Work in `~/lab/resource-management/disposable`. Write `guard.ts` with one `const d: Disposable` that holds an object literal with a `[Symbol.dispose]()` method. The method prints `disposed` with `console.log`.

  The check runs `tsc --lib esnext,dom --noEmit guard.ts`, which must report no errors, so the compiler knows the `Disposable` type. A second check looks for `Disposable` and `Symbol.dispose` in `guard.ts`.
setup: |
  mkdir -p /home/learner/lab/resource-management/disposable
hints:
  - 'The value needs a `[Symbol.dispose]()` method to satisfy `Disposable`.'
  - 'A bare `tsc` fails with `TS2550`, so add `--lib esnext,dom`.'
  - 'A type check with no errors prints nothing, so add `&& echo ok` to see that it passed.'
checks:
  - name: It type-checks with the esnext lib
    run: cd /home/learner/lab/resource-management/disposable && tsc --lib esnext,dom --noEmit guard.ts && echo ok
    expect: ok
  - name: The value has the type Disposable and a disposer keyed by the symbol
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
