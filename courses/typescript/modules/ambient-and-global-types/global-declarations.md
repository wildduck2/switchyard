---
id: global-declarations
title: "Global declarations"
summary: "Some values exist at runtime without any import, such as a flag that a bundler injects, a function that a script tag puts on `window` or a constant that the host defines. A global declaration gives such a value a type that the whole program can see. This lesson triggers the `TS2304` error for an undeclared global and fixes it in two ways. The first is a `.d.ts` script, whose top-level declarations are already global, and the second is a `declare global` block inside a module. It also shows that the declaration emits nothing, so the runtime value must come from somewhere else."
minutes: 26
objectives:
  - "Explain why an undeclared global raises `TS2304`"
  - "Declare a global value or type from an ambient `.d.ts` script"
  - "Reach the global scope from a module with `declare global`"
  - "Explain that a global declaration emits no runtime value"
  - "Choose between an ambient `.d.ts` and a `declare global` block"
sources:
  - title: "TypeScript Modules Theory: Scripts and Modules in JavaScript"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#scripts-and-modules-in-javascript
  - title: "TypeScript Handbook: Declaration Merging, Global Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#global-augmentation
  - title: "MDN: globalThis"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/globalThis
resources:
  - title: "TypeScript Handbook: Introduction to Declaration Files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
    kind: docs
    note: "What a declaration file is, and how one with no import or export adds names to the global scope. [[declaration-files]] covers writing one in full."
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "The difference between a script and a module, which decides whether the top-level names of a file are global or local. [[modules]] covers modules in full."
---

## A name that exists at runtime but not at compile time

An import is one way that code reaches a value, but not the only one. A bundler replaces `__DEV__` with `true` or `false` at build time. A `<script>` tag puts `gtag` on `window`. A test runner defines a global `expect`. In every case the value is there when the program runs, but the compiler has never seen a declaration for it, so it refuses the name. Use one with no declaration, and you get `TS2304`:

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

`TS2304: Cannot find name '__DEV__'` is the error for a name that has no declaration, and `(1,5)` points at `__DEV__` inside the `if`. The compiler does not claim that the value is missing at runtime, because it cannot know that. It says that nothing has told it that `__DEV__` is a name, let alone what type it holds. A *global declaration* is how you tell it.

## An ambient .d.ts puts names in the global scope

The simplest way is a declaration file that is a script, with no `import` and no `export`. [[declaration-files]] showed that a `.d.ts` carries types and emits nothing. One more fact matters here. A `.d.ts` with no import or export is not a module, and the top-level declarations of a file that is not a module live in the global scope. So a `declare const`, a `declare function` or a plain `interface` at the top of an ambient `.d.ts` is visible everywhere, with no import:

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

`tsc` prints no errors. `__DEV__`, `track`, `BuildInfo` and `buildInfo` are all in scope in `app.ts` without a single import, because they were declared at the top level of an ambient file. `declare const` and `declare function` give a type to a runtime value that is defined elsewhere. The plain `interface BuildInfo` is only a type, and it is global for the same reason, because it sits at the top level of a script. This is how `@types` packages, which [[typing-an-untyped-library]] covered, add names such as `process` and `describe` to the whole project.

```quiz
id: gd-script-global
question: "Why are the top-level declarations in `globals.d.ts` visible in `app.ts` without an import?"
options:
  - text: "The file has no import or export, so it is a script, and the top-level declarations of a script live in the global scope"
    correct: true
  - "Every `.d.ts` file is imported into every `.ts` file, because the compiler adds the import for you"
  - "The `declare` keyword exports a name to every file, because that is what it is for"
  - "The compiler merges each `.d.ts` into the `.ts` file with the matching name, because they share a base name"
explain: "A file with no import or export is a script, not a module. The top-level names of a script are global, so an ambient `.d.ts` script adds its `declare` and `interface` names to the whole program with no import."
```

## Reaching the global scope from a module

Inside a file that is a module, with its own imports and exports, top-level declarations are local to that module. To add a global from there, you open a `declare global { ... }` block, which reaches the global scope the same way that an ambient script does:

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

Two details matter. The first is `export {}`. `declare global` is legal only inside a module, and `export {}` makes this file one. In a file with no other import or export, which is a script, the block fails with `TS2669`. The second is `var`. A global variable is declared with `var`, because a `var` becomes a property of `globalThis`. With the type declared, the compiler knows both `globalThis.__DEV__` and the plain `__DEV__`, and the program prints `dev build`.

With `let` instead of `var`, the name is still global, but it is not a property of `globalThis`, so the assignment fails:

```console runnable
$ cat > feature-let.ts <<'EOF'
export {}

declare global {
  let LEVEL: number
}

globalThis.LEVEL = 3
EOF

$ tsc --noEmit feature-let.ts
feature-let.ts(7,12): error TS2339: Property 'LEVEL' does not exist on type 'typeof globalThis'.
```

`(7,12)` points at `LEVEL` after `globalThis.` on line 7. [[declaration-merging-and-augmentation]] covered how `declare global` merges into `Array` and other built-ins. Here it is only the way from a module to the global scope.

```quiz
id: gd-declare-global-module
question: "You write a `declare global { var FLAG: boolean }` block in a file that has no imports or exports. What happens?"
options:
  - text: "It fails with `TS2669`, because a `declare global` block is allowed only inside a module, so the file needs an `import` or `export` such as `export {}`"
    correct: true
  - "It works, because `declare global` turns any file into a module"
  - "It fails with `TS2304`, because `FLAG` has no value"
  - "Nothing happens, because a script ignores `declare global`"
explain: "A file with no import or export is already a script, whose top-level declarations are global, so the compiler rejects `declare global` there with `TS2669`. Adding `export {}` turns the file into a module, where the block is the correct way to reach the global scope."
```

## The declaration is a type, not a value

A global declaration adds a type and nothing else. `declare const __DEV__: boolean` emits no JavaScript. Compiling the ambient `.d.ts` produces no file, and the `declare global` block disappears from the output. The compiler now trusts that `__DEV__` exists and is a `boolean`, but something at runtime must provide it. That can be the bundler that inlines it, the script tag that sets it or an explicit `globalThis.__DEV__ = ...` as above. Declare a global and never supply it, and the code type-checks and then throws `ReferenceError: __DEV__ is not defined` when it runs. That is the same broken promise that [[declaration-files]] showed for the `declare` keyword. A global declaration describes the world and does not change it.

```mistakes
- **Expecting the declaration to create the value.** `declare const API_URL: string` types a global but emits nothing. If no bundler, script or assignment provides `API_URL`, the program compiles and then crashes at runtime.
- **Writing `declare global` in a script.** Without an `import` or `export`, the file is already a script, so the block is `TS2669`. Add `export {}` to make it a module, or drop the block and declare at the top level instead.
- **Using `let` or `const` for a global variable that code assigns through `globalThis`.** Declare it with `var`. A `let` or `const` global is not a property of `globalThis`, so `globalThis.LEVEL = 3` fails with `TS2339`.
- **Reaching for a global when an import would do.** A real host global such as `__DEV__` or `gtag` deserves a global declaration. A value that you own is better exported from a module and imported, so that the dependency is visible.
```

## Practice

```task
id: gd-ambient-file
title: Declare a global from an ambient file
goal: |
  Work in `~/lab/ambient-and-global-types/practice`. The setup writes a `main.ts` that uses a global `APP_VERSION`, a `string`, and a global function `report(message: string): void`, with no imports. Write an ambient declaration file `env.d.ts`, a script with no import or export, that declares both so that `main.ts` type-checks.

  One check runs `tsc --noEmit main.ts env.d.ts`, which must report no errors. Another looks for `declare const APP_VERSION` in `env.d.ts`.
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/practice
  cat > /home/learner/lab/ambient-and-global-types/practice/main.ts <<'EOF'
  report("booting " + APP_VERSION)
  EOF
hints:
  - 'An ambient `.d.ts` with no import or export declares names at the global scope.'
  - 'Use `declare const APP_VERSION: string` and `declare function report(message: string): void`.'
  - 'Type-check both files together with `tsc --noEmit main.ts env.d.ts`.'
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
  Work in `~/lab/ambient-and-global-types/practice`. Write `boot.ts`, a module that starts with `export {}`. It uses `declare global` to add a global `var featureLevel: number`, assigns `globalThis.featureLevel = 3` and prints `featureLevel`.

  One check runs `tsc --noEmit boot.ts`, which must report no errors, and another looks for `declare global` in `boot.ts`. The output of `tsx boot.ts` must be exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/practice
hints:
  - 'Start the file with `export {}` so the `declare global` block is legal.'
  - 'Inside `declare global`, declare the variable with `var`, as in `var featureLevel: number`.'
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
