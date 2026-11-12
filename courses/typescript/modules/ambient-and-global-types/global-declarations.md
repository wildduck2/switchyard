---
id: global-declarations
title: "Global declarations"
summary: "Some values exist at runtime without any import — a flag a bundler injects, a function a script tag hangs on `window`, a constant the host defines — and a global declaration is how you give one a type the whole program can see. This lesson triggers the `TS2304` you get for an undeclared global, fixes it two ways (a `.d.ts` script whose top-level declarations are already global, and a `declare global` block inside a module), and shows that the declaration emits nothing, so the runtime value must come from somewhere else."
minutes: 26
objectives:
  - "Explain why an undeclared global raises `TS2304`"
  - "Declare a global value or type from an ambient `.d.ts` script"
  - "Reach the global scope from a module with `declare global`"
  - "Explain that a global declaration emits no runtime value"
  - "Choose between an ambient `.d.ts` and a `declare global` block"
sources:
  - title: "TypeScript Handbook: Modules — The global scope"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#the-global-scope
  - title: "TypeScript Handbook: Declaration Merging — Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
resources:
  - title: "TypeScript Handbook: .d.ts files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
    kind: docs
    note: "What a declaration file is and how an ambient one with no import or export contributes names to the global scope. The companion to this lesson; writing one in full is covered in the declaration-files module, [[declaration-files]]."
  - title: "TypeScript Handbook: Modules — Theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
    kind: reference
    note: "The script-versus-module distinction that decides whether a file's top-level names are global or local. The broader module picture is in [[modules]]."
---

## A name that exists at runtime but not at compile time

A module import is one way code reaches a value, but not the only one. A bundler replaces `__DEV__` with `true` or `false` at build time. A `<script>` tag hangs `gtag` on `window`. A test runner defines a global `expect`. In every case the value is really there when the program runs — but the compiler has never seen a declaration for it, so it refuses the name. Use one with no declaration and you get `TS2304`:

```console runnable
$ mkdir -p ~/lab/ambient-and-global-types/globals

$ cd ~/lab/ambient-and-global-types/globals

$ cat > undeclared.ts <<'EOF'
if (__DEV__) {
  console.log("dev build")
}
EOF

$ tsc --noEmit undeclared.ts
undeclared.ts(1,5): error TS2304: Cannot find name '__DEV__'.
```

`TS2304: Cannot find name '__DEV__'` is the compiler's "I have no declaration for this name" error. It is not saying the value is missing at runtime — it cannot know that. It is saying nothing has told it that `__DEV__` is a name, let alone what type it holds. A **global declaration** is how you tell it.

## An ambient .d.ts puts names in the global scope

The simplest vehicle is a declaration file that is a **script** — one with no `import` and no `export`. You saw in [[declaration-files]] that a `.d.ts` carries types and emits nothing. The extra fact that matters here: a `.d.ts` with no import or export is not a module, and the top-level declarations of a non-module file live in the **global scope**. So a `declare const`, a `declare function`, or a bare `interface` written at the top of an ambient `.d.ts` is visible everywhere, with no import:

```console runnable
$ cat > globals.d.ts <<'EOF'
declare const __DEV__: boolean

declare function track(event: string): void

interface BuildInfo {
  id: string
  time: number
}

declare const buildInfo: BuildInfo
EOF

$ cat > app.ts <<'EOF'
if (__DEV__) {
  track("startup")
  console.log(buildInfo.id, buildInfo.time)
}
EOF

$ tsc --noEmit app.ts globals.d.ts
```

No errors, exit zero. `__DEV__`, `track`, `BuildInfo`, and `buildInfo` are all in scope in `app.ts` without a single import, because they were declared at the top level of an ambient file. `declare const` and `declare function` give a type to a runtime *value* defined elsewhere; the bare `interface BuildInfo` is a pure type, which is global for the same reason — it sits at the top level of a script. This is how `@types` packages like the ones in [[typing-an-untyped-library]] add names such as `process` or `describe` to your whole project.

```quiz
id: gd-script-global
question: "Why are the top-level declarations in `globals.d.ts` visible in `app.ts` without an import?"
options:
  - text: "The file has no import or export, so it is a script, and a script's top-level declarations live in the global scope"
    correct: true
  - "A `.d.ts` file is always imported automatically"
  - "`declare` keywords export their names to every file"
  - "TypeScript merges every `.d.ts` into every `.ts` by name"
explain: "A file with no import or export is a script, not a module. The top-level names of a script are global, so an ambient `.d.ts` script contributes its `declare` and `interface` names to the whole program with no import needed."
```

## Reaching the global scope from a module

Inside a file that *is* a module — one with its own imports and exports — top-level declarations are local to that module, not global. To add a global from there you open a `declare global { ... }` block, which reaches out to the global scope the same way an ambient script does:

```console runnable
$ cat > feature.ts <<'EOF'
export {}

declare global {
  var __DEV__: boolean
}

globalThis.__DEV__ = true

if (__DEV__) {
  console.log("dev build")
}
EOF

$ tsx feature.ts
dev build
```

Two things are worth naming. First, the `export {}`: `declare global` is only legal inside a module, and the `export {}` is what makes this file one — a file with no other import or export would be a script, where the block is a `TS2669` error. Second, the `var`: a global *variable* declaration uses `var`, not `let` or `const`, because that is the form that attaches to `globalThis`. With the type declared, both `globalThis.__DEV__` and the bare `__DEV__` are known, and the program prints `dev build`. The deeper mechanics of `declare global` — merging into `Array` and other built-ins — are the subject of [[declaration-merging-and-augmentation]]; here it is just the doorway from a module to the global scope.

```quiz
id: gd-declare-global-module
question: "You write a `declare global { var FLAG: boolean }` block in a file that has no imports or exports. What happens?"
options:
  - text: "`TS2669` — a `declare global` block is only allowed inside a module, so the file needs an `import` or `export` (such as `export {}`)"
    correct: true
  - "It works, because `declare global` makes any file a module"
  - "`TS2304`, because `FLAG` has no value"
  - "Nothing — `declare global` is ignored in a script"
explain: "A file with no import or export is already a script, whose top-level declarations are global, so `declare global` there is redundant and rejected with `TS2669`. Adding `export {}` turns the file into a module, where the block is the correct way to reach the global scope."
```

## The declaration is a type, not a value

A global declaration contributes a type and nothing else. `declare const __DEV__: boolean` emits no JavaScript — compiling the ambient `.d.ts` produces no file, and the `declare global` block disappears from the output. The compiler now trusts that `__DEV__` exists and is a `boolean`, but **something at runtime must actually provide it**: the bundler that inlines it, the script tag that sets it, or an explicit `globalThis.__DEV__ = ...` as above. Declare a global and never supply it, and the code type-checks and then throws `__DEV__ is not defined` when it runs — the same unkept-promise problem the `declare` keyword has in [[declaration-files]]. A global declaration describes the world; it does not change it.

```mistakes
- **Expecting the declaration to create the value.** `declare const API_URL: string` types a global but emits nothing. If no bundler, script, or assignment provides `API_URL`, the program compiles and then crashes at runtime.
- **Writing `declare global` in a script.** Without an `import` or `export` the file is already a script, so the block is `TS2669`. Add `export {}` to make it a module, or drop the block and declare at the top level instead.
- **Using `let` or `const` for a global variable.** Inside `declare global` (or an ambient script), a global *variable* is declared with `var`; `let` and `const` do not attach to `globalThis` the same way.
- **Reaching for a global when an import would do.** A true host global — `__DEV__`, `gtag` — deserves a global declaration. A value you own is better exported from a module and imported, so the dependency is visible.
```

## Practice

```task
id: gd-ambient-file
title: Declare a global from an ambient file
goal: |
  Work in `~/lab/ambient-and-global-types/practice`. A `main.ts` is already present that uses a global `APP_VERSION` (a `string`) and a global function `report(message: string): void`, with no imports. Write an ambient declaration file `env.d.ts` — a script, with no import or export — that declares both, so `main.ts` type-checks.

  A clean type-check should print:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/practice
  cat > /home/learner/lab/ambient-and-global-types/practice/main.ts <<'EOF'
  report("booting " + APP_VERSION)
  EOF
hints:
  - 'An ambient `.d.ts` with no import or export declares names at the global scope.'
  - 'Use `declare const APP_VERSION: string` and `declare function report(message: string): void`.'
  - 'Type-check both together: `tsc --noEmit main.ts env.d.ts`.'
checks:
  - name: The globals are declared and main.ts type-checks
    run: cd /home/learner/lab/ambient-and-global-types/practice && tsc --noEmit main.ts env.d.ts && echo clean
    expect: clean
  - name: env.d.ts declares APP_VERSION as a global
    run: 'cd /home/learner/lab/ambient-and-global-types/practice && grep -qE ''declare const APP_VERSION'' env.d.ts && echo found'
    expect: found
solution: |
  cd ~/lab/ambient-and-global-types/practice
  cat > env.d.ts <<'EOF'
  declare const APP_VERSION: string

  declare function report(message: string): void
  EOF
  tsc --noEmit main.ts env.d.ts && echo clean
```

```task
id: gd-declare-global-run
title: Add a global from a module and run it
goal: |
  Still in `~/lab/ambient-and-global-types/practice`, write `boot.ts` that is a module (`export {}`), uses `declare global` to add a global `var featureLevel: number`, assigns `globalThis.featureLevel = 3`, and prints `featureLevel`.

  Running it with `tsx boot.ts` must print:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/practice
hints:
  - 'Start the file with `export {}` so the `declare global` block is legal.'
  - 'Inside `declare global`, declare the variable with `var`: `var featureLevel: number`.'
  - 'Assign `globalThis.featureLevel = 3` before you read it.'
checks:
  - name: It prints the global value
    run: cd /home/learner/lab/ambient-and-global-types/practice && tsx boot.ts
    expect: '3'
  - name: It type-checks as a global declaration
    run: cd /home/learner/lab/ambient-and-global-types/practice && tsc --noEmit boot.ts && echo clean
    expect: clean
  - name: It reaches the global scope with declare global
    run: 'cd /home/learner/lab/ambient-and-global-types/practice && grep -q ''declare global'' boot.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/practice
  cat > boot.ts <<'EOF'
  export {}

  declare global {
    var featureLevel: number
  }

  globalThis.featureLevel = 3

  console.log(featureLevel)
  EOF
  tsx boot.ts
```
