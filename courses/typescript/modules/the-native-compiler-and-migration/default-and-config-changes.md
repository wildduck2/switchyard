---
id: default-and-config-changes
title: "Default and config changes"
summary: "Besides the options that it removes, the new line of compilers moves several defaults, and a project that compiled under 5.x can show new errors from these alone. TypeScript 6.0 made the changes, and 7 keeps them. This lesson confirms that strictness is on by default, so `noImplicitAny` and `strictNullChecks` both fire with no `strict` set, and that `strict: false` opts out. It shows that `types` now defaults to `[]`, so an installed `@types/node` stays unloaded until you list it, and that a missing `rootDir` now gives TS5011 and an extra `src` folder in the output. Then it meets `erasableSyntaxOnly` and its TS1294, which rejects `enum`, `namespace` and parameter properties, so that a runtime that only strips types can run your code."
minutes: 27
objectives:
  - "Confirm that strictness is the default, because `noImplicitAny` and `strictNullChecks` fire unasked"
  - "Opt out of strictness with `strict: false`, and know why you usually should not"
  - "Explain the `types: []` default and how it changes the loading of ambient `@types` packages"
  - "Shape an output tree with `rootDir` and `outDir`, and fix TS5011 when `rootDir` is missing"
  - "Use `erasableSyntaxOnly`, and recognize its TS1294 on syntax that cannot be erased"
sources:
  - title: "TypeScript tsconfig: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
  - title: "TypeScript tsconfig: erasableSyntaxOnly"
    url: https://www.typescriptlang.org/tsconfig/#erasableSyntaxOnly
  - title: "TypeScript tsconfig: types"
    url: https://www.typescriptlang.org/tsconfig/#types
resources:
  - title: "TypeScript tsconfig: rootDir"
    url: https://www.typescriptlang.org/tsconfig/#rootDir
    kind: reference
    note: "How `rootDir` sets the folder that the output tree mirrors. Pair it with `outDir`, as this lesson does."
  - title: "Node.js: Running TypeScript natively (type stripping)"
    url: https://nodejs.org/api/typescript.html
    kind: docs
    note: "Why a runtime that only strips types cannot run `enum` or `namespace`, which is the reason that `erasableSyntaxOnly` exists. Read it when you plan to run `.ts` files under Node directly."
---

## Strictness is the default now

The default most likely to show new errors on an upgrade is strictness. A modern project is strict unless it says otherwise, so you no longer opt in to `strict`, you opt out. See it with two files that would have slipped through in loose mode, and a config that never mentions `strict`.

```console
$ mkdir -p ~/lab/defaults/demo

$ cd ~/lab/defaults/demo

$ cat > strictcase.ts <<'EOF'
function len(s) {
  return s.length
}
console.log(len("hi"))
EOF

$ cat > user.ts <<'EOF'
export interface User {
  id: string
  nickname?: string
}
export function shout(u: User): string {
  return u.nickname.toUpperCase()
}
EOF

$ printf '{ "compilerOptions": { "module": "esnext", "noEmit": true }, "files": ["strictcase.ts", "user.ts"] }\n' > tsconfig.json

$ tsc -p tsconfig.json
strictcase.ts(1,14): error TS7006: Parameter 's' implicitly has an 'any' type.
user.ts(6,10): error TS18048: 'u.nickname' is possibly 'undefined'.
```

The files and the config print nothing as they are written, and the compiler reports two errors.

- TS7006 at line 1, column 14 of `strictcase.ts` is `noImplicitAny`. The parameter `s` has no type, so it would be `any`, and the strict default refuses that.
- TS18048 at line 6, column 10 of `user.ts` is `strictNullChecks`. `nickname` is optional, so it may be `undefined`, and the code calls `toUpperCase` on it without a guard.

Both come from a config that sets neither option, because both belong to the strict family, and `strict` is on by default. TypeScript 6.0 made that the default, and 7 keeps it, so `tsc6` reports the same two errors. You can switch the whole family off and watch both errors vanish.

```console
$ printf '{ "compilerOptions": { "strict": false, "module": "esnext", "noEmit": true }, "files": ["strictcase.ts", "user.ts"] }\n' > tsconfig.json

$ tsc -p tsconfig.json

$ echo "exit: $?"
exit: 0
```

With `strict: false`, the compiler prints nothing and exits with `0`. That is the setting to reach for when a large old codebase cannot absorb strictness in one commit. Reach for it knowing that you have turned off the checks that catch the most bugs, and plan to turn them back on. The fix for the real code is a guard, not a setting. `return (u.nickname ?? u.id).toUpperCase()` compiles cleanly under full strictness, because `??` falls back to `u.id` when `nickname` is `undefined`.

```quiz
id: defaults-strict
question: "You upgrade a project, and `tsc` now reports `TS7006: Parameter 's' implicitly has an 'any' type` on code that compiled before, even though your `tsconfig.json` never set `strict` or `noImplicitAny`. What changed?"
options:
  - text: "Strictness is the default, because `noImplicitAny` and the rest of the strict family are on unless you set `strict: false`"
    correct: true
  - "The native compiler invented a rule that the old one did not have, because the port changed the checker"
  - "Nothing that matters, because TS7006 is only a warning and does not affect the build"
  - "Your file is missing an import, because a missing type always comes from an import"
explain: "Since TypeScript 6.0, a project is strict by default. `noImplicitAny`, with TS7006, and `strictNullChecks`, with TS18048, are part of the strict family and apply with no option set. The fix is to type the code. For a staged migration, the way out is `strict: false`."
```

## `types: []`, so ambient packages are opt-in

The config that `tsc --init` wrote in the lesson on `tsc` and `tsgo` set `"types": []`, and that is also the default now when a config leaves `types` out. Before 6.0, `tsc` pulled every `@types/*` package in `node_modules` into the global scope. Install `@types/node` anywhere in the dependency tree, and `process`, `Buffer` and the other Node globals appeared in every file, whether that file wanted them or not. The new default stops that. Install `@types/node` and use one of its globals without listing it.

```console
$ mkdir -p ~/lab/defaults/types

$ cd ~/lab/defaults/types

$ printf '{ "name": "types-demo", "private": true }\n' > package.json

$ npm install -D @types/node

added 2 packages, and audited 3 packages in 713ms

found 0 vulnerabilities

$ printf 'console.log(process.version)\n' > env.ts

$ printf '{ "compilerOptions": { "module": "esnext", "noEmit": true }, "files": ["env.ts"] }\n' > tsconfig.json

$ tsc -p tsconfig.json
env.ts(1,13): error TS2591: Cannot find name 'process'. Do you need to install type definitions for node? Try `npm i --save-dev @types/node` and then add 'node' to the types field in your tsconfig.
```

npm adds two packages, `@types/node` and `undici-types`, which it depends on. The time that npm reports varies from run to run. The compiler then reports TS2591 at line 1, column 13, which is `process`. The types for `process` sit in `node_modules/@types/node`, but the config does not list them, so the compiler never loads them. The message says what to do, and the second half is the part that matters here, which is to add `node` to the `types` field.

```console
$ printf '{ "compilerOptions": { "types": ["node"], "module": "esnext", "noEmit": true }, "files": ["env.ts"] }\n' > tsconfig.json

$ tsc -p tsconfig.json

$ echo "exit: $?"
exit: 0
```

With `"types": ["node"]`, the compiler prints nothing and exits with `0`. So if your code uses Node globals, you say so, and if it does not, nothing leaks in. That keeps the global names of a file equal to what the project declares, which makes checking faster and less surprising. To get the old behavior back during a migration, `"types": ["*"]` loads every `@types` package again. [[declaration-files]] covers where ambient types come from and how `types` selects among them.

## `rootDir` and `outDir` shape the output tree

`rootDir` and `outDir` decide where emitted files land. `rootDir` names the base of your source tree, `outDir` names where the build goes, and the compiler mirrors the structure under `rootDir` into `outDir`. Build a source tree with two levels and compile it with only `outDir` set.

```console
$ mkdir -p ~/lab/defaults/layout/src/geometry

$ cd ~/lab/defaults/layout

$ printf 'export function area(w: number, h: number): number {\n  return w * h\n}\n' > src/geometry/rect.ts

$ printf 'import { area } from "./geometry/rect.js"\n\nconsole.log(area(3, 4))\n' > src/index.ts

$ find src -type f | sort
src/geometry/rect.ts
src/index.ts

$ printf '{ "compilerOptions": { "outDir": "dist", "module": "esnext", "target": "es2022" }, "include": ["src"] }\n' > tsconfig.json

$ tsc -p tsconfig.json
tsconfig.json(1,24): error TS5011: The common source directory of 'tsconfig.json' is './src'. The 'rootDir' setting must be explicitly set to this or another path to adjust your output's file layout.
  Visit https://aka.ms/ts6 for migration information.

$ find dist -type f | sort
dist/src/geometry/rect.js
dist/src/index.js
```

This is another default that 6.0 moved. `rootDir` used to default to the common folder of all the source files, here `src`. It now defaults to the folder that holds `tsconfig.json`. When your sources all sit in a deeper folder and you have not set `rootDir`, the compiler reports TS5011 at column 24, which is `"outDir"`. The message names the common folder, `./src`, and asks you to set `rootDir` yourself. It still writes the output, using the new default, so every file lands one level deeper, under `dist/src`. Remove that output, set `rootDir`, and build again.

```console
$ rm -rf dist

$ printf '{ "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "esnext", "target": "es2022" }, "include": ["src"] }\n' > tsconfig.json

$ tsc -p tsconfig.json

$ find dist -type f | sort
dist/geometry/rect.js
dist/index.js
```

The compiler prints nothing, and `dist` now mirrors `src` exactly. `src/geometry/rect.ts` became `dist/geometry/rect.js`, at the same relative path. Set `rootDir` to the real root of your sources, and the tree stays clean. [[building-and-bundling]] uses this to lay out the `dist` of a package.

## `erasableSyntaxOnly`, code that a type stripper can run

TypeScript has always had a few constructs that are not only types. `enum`, a `namespace` with values inside and constructor parameter properties all emit real JavaScript. That was fine when a build step turned your `.ts` into `.js`. Runtimes now run TypeScript directly by *erasing* the types and running what is left, and erasure cannot handle syntax that was meant to generate code, because there is no code to leave behind. Node 24 in the lab does exactly that, and it refuses an `enum`.

```console
$ mkdir -p ~/lab/defaults/syntax

$ cd ~/lab/defaults/syntax

$ printf 'enum Color { Red, Green, Blue }\nconst c: Color = Color.Green\nconsole.log(c)\n' > enumfile.ts

$ node enumfile.ts
file:///home/learner/lab/defaults/syntax/enumfile.ts:1
enum Color { Red, Green, Blue }
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
const c: Color = Color.Green

SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
    at parseTypeScript (node:internal/modules/typescript:68:40)
…

Node.js v24.22.2
```

Node prints the file and line, marks the whole `enum` declaration with carets and stops with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. The stack trace below it, trimmed here, shows where inside Node the stripping failed. The compiler can catch this before you run anything. `erasableSyntaxOnly` makes it reject exactly that syntax, so your source stays runnable by a type stripper. This folder has no `tsconfig.json`, so the option goes on the command line.

```console
$ tsc --noEmit enumfile.ts

$ tsc --noEmit --erasableSyntaxOnly enumfile.ts
enumfile.ts(1,6): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

Without the option, the compiler accepts the `enum` and prints nothing, because an `enum` is valid TypeScript. With it, TS1294 points at line 1, column 6, which is `Color`, the name of the enum. An `enum` compiles to a lookup object, and erasure cannot produce one. A `namespace` with a value inside is the same story.

```console
$ printf 'namespace Shapes {\n  export const pi = 3.14\n}\nconsole.log(Shapes.pi)\n' > nsfile.ts

$ tsc --noEmit --erasableSyntaxOnly nsfile.ts
nsfile.ts(1,11): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

Column 11 is `Shapes`, the name of the namespace. A constructor parameter property is refused too. It is the shorthand where `constructor(public x: number)` both declares and assigns a field, which again means emitted code.

```console
$ printf 'class Point {\n  constructor(public x: number, public y: number) {}\n}\nconsole.log(new Point(1, 2).x)\n' > ppfile.ts

$ tsc --noEmit --erasableSyntaxOnly ppfile.ts
ppfile.ts(2,15): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
ppfile.ts(2,33): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

There are two errors, one for each parameter property, at columns 15 and 33 of line 2, where each `public` starts. Syntax that is only about types is untouched. `type`, `interface`, annotations, `satisfies` and `as` all erase cleanly and compile under the option.

```console
$ cat > clean.ts <<'EOF'
type Id = string
interface User {
  id: Id
  name: string
}
const u: User = { id: "u1", name: "Ada" }
console.log(u.name satisfies string)
EOF

$ tsc --noEmit --erasableSyntaxOnly clean.ts

$ echo "exit: $?"
exit: 0

$ node clean.ts
Ada
```

The compiler prints nothing and exits with `0`, and Node strips the types and prints `Ada`.

`erasableSyntaxOnly` is not on by default, and `tsc --init` does not set it. It is the option to set on the day that you want your `.ts` files to run under the type stripping of Node without a build step. The replacements are ordinary. Use a union of string literals or a `const` object instead of an `enum`, a module instead of a `namespace`, and an explicit field with an assignment instead of a parameter property. [[enums-and-const]] and [[namespaces]] show those forms. When you see TS1294, the fix is always to write the erasable version.

```quiz
id: defaults-erasable
question: "With `erasableSyntaxOnly: true`, the compiler reports `TS1294: This syntax is not allowed` on an `enum`. Why is an `enum` refused, when a `type` or `interface` is fine?"
options:
  - text: "An `enum` emits a real runtime object, because it compiles to a lookup table that erasure cannot produce, and `type` and `interface` erase to nothing"
    correct: true
  - "`enum` is gone from the language in TypeScript 7, because the native compiler dropped it"
  - "`erasableSyntaxOnly` turns off all class and object syntax, because objects need runtime code"
  - "The `enum` is invalid syntax whatever the setting, because enums need a value for each member"
explain: "`erasableSyntaxOnly` permits only syntax that disappears when types are erased. `enum`, a `namespace` with values and parameter properties all generate JavaScript, so a runtime that only strips types has nothing to run. Constructs that are only types erase cleanly, so they are allowed. Without the option, the same `enum` compiles without an error."
```

```mistakes
- **Assuming that an upgrade changes no behavior because you changed no code.** Moved defaults, such as strictness, `types: []` and `rootDir`, can show errors on source that you did not touch. That is the upgrade working as intended. Read each error, then fix the code or set the default back on purpose.
- **Reaching for `strict: false` as the first move.** It silences the checks that catch the most bugs. For a staged migration, it is defensible as a temporary step. As a permanent setting, it throws away most of what TypeScript is for.
- **Turning on `erasableSyntaxOnly` and expecting your enums to keep working.** They will not, and that is the point. Turn it on only when you intend to run `.ts` files under a type stripper, and move `enum`, `namespace` and parameter properties to their erasable forms first.
- **Forgetting that `types: []` hides Node globals.** If `process` or `Buffer` suddenly fails with TS2591 after an upgrade, you need `"types": ["node"]`, with `@types/node` installed. The globals did not vanish, they stopped loading unasked.
- **Ignoring TS5011 because the build still wrote files.** The compiler emits even with this error, so the files land under `dist/src` and every path that pointed at `dist` breaks. Set `rootDir` to the folder that holds your sources.
```

## Practice

```task
id: defaults-fix-strict
title: Fix code the strict default now rejects
goal: |
  Work in `~/lab/defaults/strict`, where `profile.ts` has a function that reads an optional property without a guard, so `tsc` reports TS18048 under the strict default. Fix the code so that the module compiles cleanly, and keep strictness on. Do not add `strict: false`. Guard the optional value instead.

  One check confirms that the config does not turn strictness off and prints `honest`. The other runs `tsc -p tsconfig.json` and must print exactly:

  ```
  clean
  ```
folder: /home/learner/lab/defaults/strict
setup: |
  mkdir -p /home/learner/lab/defaults/strict
  cat > /home/learner/lab/defaults/strict/profile.ts <<'EOF'
  export interface Account {
    id: string
    displayName?: string
  }
  export function label(a: Account): string {
    return a.displayName.trim()
  }
  EOF
  cat > /home/learner/lab/defaults/strict/tsconfig.json <<'EOF'
  { "compilerOptions": { "module": "esnext", "noEmit": true }, "files": ["profile.ts"] }
  EOF
hints:
  - '`displayName` is optional, so it may be `undefined`, and the strict default forbids using it without a guard.'
  - 'Provide a fallback with `??`, such as `(a.displayName ?? a.id).trim()`.'
  - 'Leave the config strict. Do not add `strict: false`.'
checks:
  - name: The module compiles under the strict default
    run: cd /home/learner/lab/defaults/strict && tsc -p tsconfig.json && echo clean
    expect: clean
  - name: Strictness was not switched off
    run: cd /home/learner/lab/defaults/strict && grep -Eq 'strict.*false' tsconfig.json && echo cheated || echo honest
    expect: honest
solution: |
  cd ~/lab/defaults/strict
  cat > profile.ts <<'EOF'
  export interface Account {
    id: string
    displayName?: string
  }
  export function label(a: Account): string {
    return (a.displayName ?? a.id).trim()
  }
  EOF
  tsc -p tsconfig.json && echo clean
```

```task
id: defaults-erasable-migrate
title: Make an enum erasable
goal: |
  Work in `~/lab/defaults/erase`, where `level.ts` uses an `enum` and the project sets `erasableSyntaxOnly: true`, so `tsc` reports TS1294. Replace the `enum` with an erasable equivalent, such as a `const` array `as const` with a union type taken from it, so that the file compiles under the option while `level.ts` still exports a `Level` type and a `levels` value.

  One check confirms that no `enum` is left in `level.ts` and prints `removed`. The other runs `tsc -p tsconfig.json` and must print exactly:

  ```
  erasable
  ```
folder: /home/learner/lab/defaults/erase
setup: |
  mkdir -p /home/learner/lab/defaults/erase
  cat > /home/learner/lab/defaults/erase/level.ts <<'EOF'
  export enum Level {
    Low = "low",
    High = "high",
  }
  export const levels = [Level.Low, Level.High]
  EOF
  cat > /home/learner/lab/defaults/erase/tsconfig.json <<'EOF'
  { "compilerOptions": { "erasableSyntaxOnly": true, "module": "esnext", "noEmit": true }, "files": ["level.ts"] }
  EOF
hints:
  - 'Replace the `enum` with `export const levels = ["low", "high"] as const` and `export type Level = (typeof levels)[number]`.'
  - 'No `enum`, `namespace` or parameter property may remain, because those are what TS1294 rejects.'
  - 'Compile with `tsc -p tsconfig.json`, which prints nothing and exits with `0`.'
checks:
  - name: The file compiles under erasableSyntaxOnly
    run: cd /home/learner/lab/defaults/erase && tsc -p tsconfig.json && echo erasable
    expect: erasable
  - name: The enum is gone
    run: cd /home/learner/lab/defaults/erase && grep -q 'enum' level.ts && echo stillthere || echo removed
    expect: removed
solution: |
  cd ~/lab/defaults/erase
  cat > level.ts <<'EOF'
  export const levels = ["low", "high"] as const
  export type Level = (typeof levels)[number]
  EOF
  tsc -p tsconfig.json && echo erasable
```
