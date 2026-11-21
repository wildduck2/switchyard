---
id: augmenting-built-ins
title: "Augmenting built-ins"
summary: "Open interfaces describe the built-in types, such as `Array`, `String` and the `NodeJS.ProcessEnv` behind `process.env`, and `declare global` reaches `globalThis`. So you can add members to them, but because they are global, the change reaches every file and needs care. This lesson adds a typed property to `globalThis`, a method to `String` with its prototype implementation and a method to `Array` from an ambient `.d.ts`. It narrows `process.env` to the keys that a program expects, shows the `TS2591` error that tells you `process` comes from `@types/node`, and keeps the type and the runtime value of every augmentation in step."
minutes: 27
objectives:
  - "Add a typed property to `globalThis` and assign it"
  - "Add a method to a built-in such as `String`, with a matching prototype implementation"
  - "Augment a built-in from an ambient `.d.ts` without `declare global`"
  - "Narrow `process.env` by augmenting `NodeJS.ProcessEnv`"
  - "Augment built-ins safely, with honest types and only when needed"
sources:
  - title: "TypeScript Handbook: Declaration Merging, Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
  - title: "Node.js: process.env"
    url: https://nodejs.org/api/process.html#processenv
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The merging rules that make augmentation possible, where an interface with the same name adds to the existing one. [[declaration-merging-and-augmentation]] covers the mechanism in full."
  - title: "npm: @types/node"
    url: https://www.npmjs.com/package/@types/node
    kind: reference
    note: "The package that supplies the `process` global and the `NodeJS.ProcessEnv` interface that this lesson narrows. [[typing-node]] covers typing a Node program from end to end."
---

## Open interfaces you can add to

The standard library declares `Array`, `String`, `Window` and the rest as interfaces, and an interface is open. A second declaration with the same name merges into it instead of replacing it. That is what lets you add a member to a built-in. The risk is real too. A built-in is global, so your addition is visible to every file and every library in the program. The rule that keeps it safe is the one that [[declaration-merging-and-augmentation]] gave for module augmentation. An augmentation has two halves, a type and a runtime value, and both must be present and must agree.

Start with the simplest target, `globalThis` itself. You declare a typed global property with `var` inside `declare global`, and then assign it at runtime:

```console runnable
$ mkdir -p ~/lab/ambient-and-global-types/augment

$ cd ~/lab/ambient-and-global-types/augment

$ cat > config.ts <<'EOF'
export {}

declare global {
  var appConfig: {
    name: string
    debug: boolean
  }
}

globalThis.appConfig = { name: "switchyard", debug: false }

console.log(appConfig.name, appConfig.debug)
EOF

$ tsx config.ts
switchyard false
```

The `var appConfig` inside `declare global` is the type half, and `globalThis.appConfig = ...` is the runtime half. With both, `appConfig` is a known, typed global, and the program prints `switchyard false`. Skip the assignment, and the file still type-checks but throws `ReferenceError: appConfig is not defined` when it runs. Every global declaration carries that risk.

## A method on a built-in prototype

Adding a method to a built-in follows the same two halves. Declare the member on the interface, and implement it on the prototype. Here `String` gets a `truncate` method:

```console runnable
$ cat > truncate.ts <<'EOF'
export {}

declare global {
  interface String {
    truncate(max: number): string
  }
}

String.prototype.truncate = function (this: string, max: number): string {
  return this.length <= max ? this.valueOf() : this.slice(0, max) + "..."
}

console.log("hello world".truncate(5))
EOF

$ tsx truncate.ts
hello...
```

`"hello world".truncate(5)` is `"hello..."`. The `interface String` block merged `truncate` into the built-in type, so the call type-checks, and `String.prototype.truncate = ...` put a real function there, so it runs. The `this: string` parameter types `this` inside the function, and `this.valueOf()` returns the plain string. The point here is the habit. Declare the type, supply the implementation and keep them in step.

There is a second way to write the type half. A `.d.ts` that is a script, with no import and no export, is already in the global scope. So you augment a built-in there by declaring an interface with the same name at the top level, with no `declare global` around it:

```console runnable
$ cat > extras.d.ts <<'EOF'
interface Array<T> {
  pick(index: number): T | undefined
}
EOF

$ cat > pick-use.ts <<'EOF'
const value: string | undefined = ["a", "b", "c"].pick(1)
console.log(value)
EOF

$ tsc --noEmit pick-use.ts extras.d.ts

$ echo "exit $?"
exit 0
```

`extras.d.ts` adds `pick` to the global `Array` interface with a plain `interface Array<T>`, because the top level of the file is the global scope. The runtime half, `Array.prototype.pick = ...`, still has to live in a real module somewhere, because a `.d.ts` emits nothing. Use `declare global` inside a module, and use a plain interface inside an ambient `.d.ts` script. Both produce the same merge.

```quiz
id: ab-two-halves
question: "You add `truncate` to `interface String` and your code type-checks, but at runtime it throws `TypeError: \"hello world\".truncate is not a function`. What did you forget?"
options:
  - text: "The runtime half, `String.prototype.truncate = ...`, because an augmentation needs both the type and the real implementation"
    correct: true
  - "To export the `String` interface, because a global interface must be exported"
  - "To set `strict` to false, because strict mode hides prototype methods"
  - "To add `truncate` to `Object` as well, because strings inherit from `Object`"
explain: "Declaring the method on the interface satisfies the type-checker, but nothing runs until you assign the real function to the prototype. Every augmentation has two halves. A type with no implementation compiles and then fails when called."
```

## Narrowing process.env

The most useful augmentation in real projects types `process.env`. By default, every `process.env.X` is `string | undefined`, because an environment variable might not be set. Narrowing it to the exact keys that your program expects, with their types, turns hidden `undefined` bugs into compile errors. The target is the `NodeJS.ProcessEnv` interface, augmented through `declare global`:

```console runnable
$ cat > env.ts <<'EOF'
declare global {
  namespace NodeJS {
    interface ProcessEnv {
      NODE_ENV: "development" | "production" | "test"
      PORT: string
    }
  }
}

export {}

const parsed = Number(process.env.PORT)
console.log(parsed)
EOF

$ tsc --noEmit env.ts
env.ts(12,23): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

`TS2591` at `(12,23)` points at `process`, and it shows that the `process` value does not exist in a project without Node types. This augmentation is for a Node project, where `@types/node` supplies both the global `process` and the base `NodeJS.ProcessEnv` interface. Your block then merges extra keys into that interface. Install `@types/node` and name it in `types`, as the previous lesson showed, and the error is gone. [[typing-node]] covers typing a Node program in full. Your `declare global` block does not create `ProcessEnv`. It adds to the one that `@types/node` already defines.

You can still see the effect of the narrowing here without installing anything. Declare a minimal `process` yourself, so that the type flows through:

```console runnable
$ cat > env-effect.ts <<'EOF'
declare namespace NodeJS {
  interface ProcessEnv {
    NODE_ENV: "development" | "production" | "test"
    PORT: string
  }
}

declare const process: { env: NodeJS.ProcessEnv }

const port: number = process.env.PORT
EOF

$ tsc --noEmit env-effect.ts
env-effect.ts(10,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

The error at `(10,7)` points at `port`, and it shows that `process.env.PORT` is now typed `string`, so the compiler catches the assignment to a `number`. With `@types/node` and no augmentation, it would be `string | undefined`, which says nothing about whether this program needs it. In a real project, you write only the `declare global` block from the previous example and let `@types/node` provide `process`. The resulting types are the same.

```quiz
id: ab-process-env
question: "What does augmenting `NodeJS.ProcessEnv` with `PORT: string` and `NODE_ENV: \"development\" | \"production\"` give you?"
options:
  - text: "`process.env.PORT` is typed `string` and `process.env.NODE_ENV` is the union, which is narrower than `string | undefined`, so the compiler catches mistakes"
    correct: true
  - "It sets the values of those environment variables, because the declaration runs at startup"
  - "It stops the program unless those variables are defined, because the types are checked at runtime"
  - "It replaces `@types/node` entirely, because the new interface wins"
explain: "The augmentation changes only types, not runtime values. It narrows `process.env` from the loose `string | undefined` to the keys and types that you declare, so reading an expected variable is type-safe. Something still has to set the real value at runtime."
```

```mistakes
- **Declaring the type and skipping the implementation.** A method on `interface String` with no `String.prototype` assignment type-checks and throws at runtime. Always write both halves.
- **Augmenting a prototype when a plain function would do.** Adding to `Array.prototype` is global and can clash with other code or with a future standard method. Prefer a plain function unless a method reads clearly better, and never ship a prototype augmentation from a library.
- **Declaring `process.env` keys that are not guaranteed.** Typing `PORT: string` promises that it is always set. If it might be absent, type it `string | undefined` and handle the gap, or a runtime crash gets past the compiler.
- **Using `let` or `const` for a global variable that code assigns through `globalThis`.** Declare it with `var`. A `let` or `const` global is not a property of `globalThis`, so the assignment fails with `TS2339`.
```

## Practice

```task
id: ab-augment-number
title: Add a clamp method to Number
goal: |
  Work in `~/lab/ambient-and-global-types/augment-task`. Write `clamp.ts`, a module that starts with `export {}`. It augments `interface Number` with a method `clamp(min: number, max: number): number`, implements it on `Number.prototype` to return the value held inside the range from `min` to `max`, and prints `(15).clamp(0, 10)`.

  One check runs `tsc --noEmit clamp.ts`, which must report no errors, and another looks for `interface Number` in `clamp.ts`. The output of `tsx clamp.ts` must be exactly:

  ```
  10
  ```
folder: /home/learner/lab/ambient-and-global-types/augment-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/augment-task
hints:
  - 'Start with `export {}`, then `declare global { interface Number { clamp(min: number, max: number): number } }`.'
  - 'Implement it with `Number.prototype.clamp = function (this: number, min: number, max: number) { return Math.min(Math.max(this, min), max) }`.'
  - 'Call it with parentheses around the literal, as in `(15).clamp(0, 10)`.'
checks:
  - name: The clamp method returns the pinned value
    run: cd /home/learner/lab/ambient-and-global-types/augment-task && tsx clamp.ts
    expect: '10'
  - name: It type-checks as a global augmentation
    run: cd /home/learner/lab/ambient-and-global-types/augment-task && tsc --noEmit clamp.ts && echo clean
    expect: clean
  - name: It augments the Number interface
    run: 'cd /home/learner/lab/ambient-and-global-types/augment-task && grep -q ''interface Number'' clamp.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/augment-task
  cat > clamp.ts <<'EOF'
  export {}

  declare global {
    interface Number {
      clamp(min: number, max: number): number
    }
  }

  Number.prototype.clamp = function (this: number, min: number, max: number): number {
    return Math.min(Math.max(this, min), max)
  }

  console.log((15).clamp(0, 10))
  EOF
  tsx clamp.ts
```

```task
id: ab-typed-global
title: Add a typed object to globalThis
goal: |
  Work in `~/lab/ambient-and-global-types/augment-task`. Write `runtime.ts`, a module that starts with `export {}`. It declares a typed global `var runtime: { env: string; version: number }` with `declare global`, assigns `globalThis.runtime = { env: "prod", version: 2 }` and prints `runtime.env` and `runtime.version`.

  One check runs `tsc --noEmit runtime.ts`, which must report no errors, and another looks for `var runtime` in `runtime.ts`. The output of `tsx runtime.ts` must be exactly:

  ```
  prod 2
  ```
folder: /home/learner/lab/ambient-and-global-types/augment-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/augment-task
hints:
  - 'Declare the global as a `var` inside `declare global`, typed as an object with `env` and `version`.'
  - 'Assign `globalThis.runtime = { env: "prod", version: 2 }` before reading it.'
  - 'Print both fields with `console.log(runtime.env, runtime.version)`.'
checks:
  - name: It prints the typed global fields
    run: cd /home/learner/lab/ambient-and-global-types/augment-task && tsx runtime.ts
    expect: 'prod 2'
  - name: It type-checks cleanly
    run: cd /home/learner/lab/ambient-and-global-types/augment-task && tsc --noEmit runtime.ts && echo clean
    expect: clean
  - name: It declares the global with var
    run: 'cd /home/learner/lab/ambient-and-global-types/augment-task && grep -qE ''var runtime'' runtime.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/augment-task
  cat > runtime.ts <<'EOF'
  export {}

  declare global {
    var runtime: {
      env: string
      version: number
    }
  }

  globalThis.runtime = { env: "prod", version: 2 }

  console.log(runtime.env, runtime.version)
  EOF
  tsx runtime.ts
```
