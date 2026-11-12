---
id: augmenting-built-ins
title: "Augmenting built-ins"
summary: "The built-in types are described by open interfaces — `Array`, `String`, `globalThis`, and the `NodeJS.ProcessEnv` behind `process.env` — so you can add members to them, but because they are global the change is felt everywhere and needs care. This lesson adds a typed property to `globalThis`, a method to `String` with its matching prototype implementation, a method to `Array` from an ambient `.d.ts`, and narrows `process.env` to the exact keys your program expects — showing the `TS2591` that proves the `process` value comes from `@types/node`, and the two-halves rule that keeps every augmentation honest."
minutes: 27
objectives:
  - "Add a typed property to `globalThis` and assign it"
  - "Add a method to a built-in like `String` with a matching prototype"
  - "Augment a built-in from an ambient `.d.ts` without `declare global`"
  - "Narrow `process.env` by augmenting `NodeJS.ProcessEnv`"
  - "Augment built-ins safely — honest types, sparing use"
sources:
  - title: "TypeScript Handbook: Declaration Merging — Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
  - title: "Node.js: process.env"
    url: https://nodejs.org/api/process.html#processenv
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The merging rules that make augmentation possible — a same-name interface adds to the existing one. The mechanism in full is the subject of [[declaration-merging-and-augmentation]]."
  - title: "DefinitelyTyped: @types/node"
    url: https://www.npmjs.com/package/@types/node
    kind: reference
    note: "The package that supplies the `process` global and the `NodeJS.ProcessEnv` interface this lesson narrows. Typing a Node program end to end is covered in [[typing-node]]."
---

## Open interfaces you can add to

The standard library declares `Array`, `String`, `Window`, and the rest as **interfaces**, and an interface is open: a second declaration with the same name merges into it rather than replacing it. That is what lets you add a member to a built-in. The power is real and so is the risk — a built-in is global, so your addition is visible to every file and every library in the program. The rule that keeps it safe is the one from module augmentation: an augmentation has **two halves**, a type and a runtime value, and both must be present and must agree.

Start with the simplest target, `globalThis` itself. A typed global property is declared with `var` inside `declare global`, then assigned at runtime:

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

The `var appConfig` inside `declare global` is the type half; the `globalThis.appConfig = ...` is the runtime half. With both, `appConfig` is a known, typed global and prints `switchyard false`. Skip the assignment and it type-checks and then throws at runtime; that is the unkept promise a global declaration always risks.

## A method on a built-in prototype

Adding a *method* to a built-in follows the same two-halves shape: declare the member on the interface, implement it on the prototype. Here `String` gains a `truncate` method:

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

`"hello world".truncate(5)` is `"hello..."`. The `interface String` block merged `truncate` into the built-in type so the call checks, and `String.prototype.truncate = ...` put a real function there so it runs. The underlying merging — a same-name interface adding to the existing one — is the subject of [[declaration-merging-and-augmentation]]; here the point is the discipline: declare the type, supply the implementation, keep them in step.

There is a second way to write the type half. A `.d.ts` that is a script — no import, no export — is already at the global scope, so you augment a built-in there by declaring the same-name interface at the top level, with no `declare global` wrapper:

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

`extras.d.ts` adds `pick` to the global `Array` interface with a bare `interface Array<T>`, because the file's top level *is* the global scope. (The runtime half — `Array.prototype.pick = ...` — still has to live in a real module somewhere, since a `.d.ts` emits nothing.) Use `declare global` inside a module; use a bare interface inside an ambient `.d.ts` script. Same merge, two settings.

```quiz
id: ab-two-halves
question: "You add `truncate` to `interface String` and your code type-checks, but at runtime it throws `truncate is not a function`. What did you forget?"
options:
  - text: "The runtime half — `String.prototype.truncate = ...` — an augmentation needs both the type declaration and the real implementation"
    correct: true
  - "To export the `String` interface"
  - "To set `strict` to false"
  - "To add `truncate` to `Object` as well"
explain: "Declaring the method on the interface satisfies the type-checker, but nothing runs until you assign the actual function to the prototype. Every augmentation has two halves; a type with no implementation compiles and then fails when called."
```

## Narrowing process.env

The most useful real-world augmentation types `process.env`. By default every `process.env.X` is `string | undefined`, because environment variables might not be set. Narrowing it to the exact keys your program expects — and their types — turns silent `undefined` bugs into compile errors. The target is the `NodeJS.ProcessEnv` interface, augmented through `declare global`:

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

`TS2591` is the tell: in a bare project the `process` *value* does not exist. This augmentation is for a Node project, where `@types/node` supplies both the global `process` and the base `NodeJS.ProcessEnv` interface — your block then merges extra keys into that interface. Add `@types/node` and name it in `types` (the previous lesson), and the error is gone; typing a Node program in full is [[typing-node]]. Your `declare global` block is not creating `ProcessEnv`, it is adding to the one `@types/node` already defines.

You can still see the *effect* of the narrowing here without installing anything, by declaring a minimal `process` yourself so the type flows:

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

The error is the proof: `process.env.PORT` is now typed `string`, so assigning it to a `number` is caught. Before the augmentation it would have been `string | undefined`, hiding both the missing-value case and the wrong-type case. In a real project you write only the `declare global` block from the previous example and let `@types/node` provide `process`; the typing result is the same.

```quiz
id: ab-process-env
question: "What does augmenting `NodeJS.ProcessEnv` with `PORT: string` and `NODE_ENV: \"development\" | \"production\"` give you?"
options:
  - text: "`process.env.PORT` is typed `string` and `process.env.NODE_ENV` the union — narrower than the default `string | undefined`, so mistakes are caught at compile time"
    correct: true
  - "It sets the values of those environment variables at runtime"
  - "It stops the program unless those variables are defined"
  - "It replaces `@types/node` entirely"
explain: "The augmentation only changes types, not runtime values. It narrows `process.env` from the permissive `string | undefined` to the exact keys and types you declare, so reading an expected variable is type-safe — but something still has to set the real value at run time."
```

```mistakes
- **Declaring the type and skipping the implementation.** A method on `interface String` with no `String.prototype` assignment type-checks and throws at runtime. Both halves, always.
- **Augmenting a prototype when a free function would do.** Adding to `Array.prototype` is global and can clash with other code or a future standard method. Prefer a plain function unless a method genuinely reads better — and never ship a prototype augmentation from a library.
- **Declaring `process.env` keys that are not really guaranteed.** Typing `PORT: string` promises it is always set. If it might be absent, type it `string | undefined` and handle the gap, or you have moved a runtime crash past the compiler.
- **Using `let` or `const` for a global variable.** A global declared in `declare global` uses `var`; `let` and `const` do not attach to `globalThis` the way you expect.
```

## Practice

```task
id: ab-augment-number
title: Add a clamp method to Number
goal: |
  Work in `~/lab/ambient-and-global-types/augment-task`. Write `clamp.ts` that is a module (`export {}`), augments `interface Number` with a method `clamp(min: number, max: number): number`, implements it on `Number.prototype` to return the value pinned into the `[min, max]` range, and prints `(15).clamp(0, 10)`.

  Running it must print:

  ```
  10
  ```
folder: /home/learner/lab/ambient-and-global-types/augment-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/augment-task
hints:
  - 'Start with `export {}`, then `declare global { interface Number { clamp(min: number, max: number): number } }`.'
  - 'Implement it: `Number.prototype.clamp = function (this: number, min: number, max: number) { return Math.min(Math.max(this, min), max) }`.'
  - 'Call it with parentheses around the literal: `(15).clamp(0, 10)`.'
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
  Still in `~/lab/ambient-and-global-types/augment-task`, write `runtime.ts` that is a module (`export {}`), declares a typed global `var runtime: { env: string; version: number }` with `declare global`, assigns `globalThis.runtime = { env: "prod", version: 2 }`, and prints `runtime.env` and `runtime.version`.

  Running it must print:

  ```
  prod 2
  ```
folder: /home/learner/lab/ambient-and-global-types/augment-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/augment-task
hints:
  - 'Declare the global as a `var` inside `declare global`, typed as an object with `env` and `version`.'
  - 'Assign `globalThis.runtime = { env: "prod", version: 2 }` before reading it.'
  - 'Print both fields: `console.log(runtime.env, runtime.version)`.'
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
