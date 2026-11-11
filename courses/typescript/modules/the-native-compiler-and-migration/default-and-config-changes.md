---
id: default-and-config-changes
title: "Default and config changes"
summary: "Beyond the options it removes, TypeScript 7 moves some defaults and adds a config knob worth knowing — and an upgrade that compiled under 5.x can surface new errors purely from these. This lesson confirms that strictness is on by default (both `noImplicitAny` and `strictNullChecks` fire with no `strict` flag set, and `strict: false` opts out), reads the `types: []` default that stops ambient `@types` packages from loading unasked, drives `rootDir`/`outDir` to shape the output tree, and meets `erasableSyntaxOnly` — the `TS1294` that rejects `enum`, `namespace`, and parameter properties so your code can also run under a runtime that only strips types."
minutes: 27
objectives:
  - "Confirm strictness is the default: `noImplicitAny` and `strictNullChecks` fire unasked"
  - "Opt out of strictness with `strict: false` and know why you usually should not"
  - "Explain the `types: []` default and how it changes ambient `@types` loading"
  - "Shape an output tree with `rootDir` and `outDir`"
  - "Use `erasableSyntaxOnly` and recognise its `TS1294` on non-erasable syntax"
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
    note: "How `rootDir` sets the longest common path that the output tree mirrors. Pair it with `outDir`, as this lesson does."
  - title: "Node.js: Running TypeScript natively (type stripping)"
    url: https://nodejs.org/api/typescript.html
    kind: docs
    note: "Why a runtime that only strips types cannot run `enum` or `namespace`. The reason `erasableSyntaxOnly` exists — read it when you plan to run `.ts` under Node directly."
---

## Strictness is the default now

The single default most likely to surface new errors on an upgrade is strictness. A modern project is strict unless it says otherwise — you do not opt *in* to `strict` any more, you opt *out*. See it with a file that would have slipped through loose mode. Nothing in this config sets `strict`:

```console
$ cat strictcase.ts
function len(s) {
  return s.length
}
console.log(len("hi"))

$ cat tsconfig.json
{ "compilerOptions": { "module": "esnext", "noEmit": true }, "files": ["strictcase.ts"] }

$ tsc -p tsconfig.json
strictcase.ts(1,14): error TS7006: Parameter 's' implicitly has an 'any' type.
```

`TS7006` is `noImplicitAny` talking, and it fired without being asked — because `strict` is on by default and `noImplicitAny` is part of the strict family. The null side of strictness is on too. Here is a module whose optional property is used without a guard:

```console
$ cat user.ts
export interface User {
  id: string
  nickname?: string
}
export function shout(u: User): string {
  return u.nickname.toUpperCase()
}

$ tsc -p tsconfig.user.json
user.ts(6,10): error TS18048: 'u.nickname' is possibly 'undefined'.
```

`TS18048` is `strictNullChecks`. Both errors come from a config that mentions neither option. You *can* switch the whole family off — and watch both errors vanish:

```console
$ cat tsconfig.loose.json
{ "compilerOptions": { "strict": false, "module": "esnext", "noEmit": true }, "files": ["user.ts"] }

$ tsc -p tsconfig.loose.json

$ echo "exit: $?"
exit: 0
```

`strict: false` turns off the strict family, and the once-failing file compiles. That is the knob to reach for if a large legacy codebase cannot absorb strictness in one commit — but reach for it knowing you have turned off the checks that catch the most bugs, and plan to turn it back on. The fix for the real code is a guard, not a flag: `return (u.nickname ?? u.id).toUpperCase()` compiles clean under full strictness.

```quiz
id: defaults-strict
question: "You upgrade a project and `tsc` now reports `TS7006: Parameter 's' implicitly has an 'any' type` on code that compiled before, even though your `tsconfig.json` never set `strict` or `noImplicitAny`. What changed?"
options:
  - text: "Strictness is the default — `noImplicitAny` and the rest of the strict family are on unless you set `strict: false`"
    correct: true
  - "The native compiler invented a new rule that the old one did not have"
  - "`TS7006` is only a warning and does not affect the build"
  - "Your file is missing an import, which is the real cause"
explain: "A modern TypeScript project is strict by default. `noImplicitAny` (`TS7006`) and `strictNullChecks` (`TS18048`) are part of the strict family and apply with no option set. The fix is to type the code; the escape hatch, for a staged migration, is `strict: false`."
```

## `types: []` — ambient packages are opt-in

The generated config from the previous lesson set `"types": []`, and that is a meaningful default. Historically, `tsc` pulled *every* `@types/*` package in `node_modules` into the global scope automatically — install `@types/node` anywhere in the dependency tree and `process`, `Buffer`, and friends appeared as globals in every file, whether that file wanted them or not. The modern default, `types: []`, stops that: ambient type packages are included only when you list them. If your code uses Node globals, you say so — `"types": ["node"]` — and if it does not, nothing leaks in. This keeps a file's global surface equal to what the project actually declares, which is both faster to check and less surprising. The module [[declaration-files]] covers where ambient types come from and how `types` selects among them.

## `rootDir` and `outDir` shape the output tree

`rootDir` and `outDir` decide where emitted files land. `rootDir` names the base of your source tree; `outDir` names where the build goes; and the compiler mirrors the structure under `rootDir` into `outDir`. Build a two-level source tree and look:

```console
$ find src -type f | sort
src/geometry/rect.ts
src/index.ts

$ cat tsconfig.json
{ "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "esnext", "target": "es2022" }, "include": ["src"] }

$ tsc -p tsconfig.json

$ find dist -type f | sort
dist/geometry/rect.js
dist/index.js
```

`dist` reproduces `src` exactly — `src/geometry/rect.ts` became `dist/geometry/rect.js` at the same relative path. Set `rootDir` wrong (too high, or left to be inferred across scattered files) and the output tree gains extra nesting to preserve the common ancestor; set it to the real root of your sources and the tree stays clean. The module [[building-and-bundling]] uses this to lay out a package's `dist`.

## `erasableSyntaxOnly` — code that a type-stripper can run

TypeScript has always had a few constructs that are *not* just types: `enum`, `namespace` with runtime members, and constructor parameter properties all **emit real JavaScript**. That was fine when a build step turned your `.ts` into `.js`. But runtimes now run TypeScript directly by *erasing* the types and executing what is left — and erasure cannot handle syntax that was supposed to generate code, because there is no code to leave behind. `erasableSyntaxOnly` makes the compiler reject exactly that syntax, so your source stays runnable by a type-stripper. Turn it on and point it at an `enum`:

```console
$ cat enumfile.ts
enum Color { Red, Green, Blue }
const c: Color = Color.Green
console.log(c)

$ cat tsconfig.json
{ "compilerOptions": { "erasableSyntaxOnly": true, "module": "esnext", "noEmit": true }, "files": ["enumfile.ts"] }

$ tsc -p tsconfig.json
enumfile.ts(1,6): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

`TS1294` points at the `enum` keyword: an `enum` compiles to a lookup object, which erasure cannot produce. A `namespace` with a value inside is the same story:

```console
$ cat nsfile.ts
namespace Shapes {
  export const pi = 3.14
}
console.log(Shapes.pi)

$ tsc -p tsconfig.ns.json
nsfile.ts(1,11): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

So is a constructor parameter property — the shorthand where `constructor(public x: number)` both declares and assigns a field, which again means emitted code:

```console
$ cat ppfile.ts
class Point {
  constructor(public x: number, public y: number) {}
}
console.log(new Point(1, 2).x)

$ tsc -p tsconfig.pp.json
ppfile.ts(2,15): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
ppfile.ts(2,33): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

Two errors, one per parameter property. Purely type-level syntax is untouched — `type`, `interface`, annotations, `satisfies`, `as` all erase cleanly and compile fine under the flag:

```console
$ cat clean.ts
type Id = string
interface User {
  id: Id
  name: string
}
const u: User = { id: "u1", name: "Ada" }
console.log(u.name satisfies string)

$ tsc -p tsconfig.clean.json

$ echo "exit: $?"
exit: 0
```

`erasableSyntaxOnly` is not on by default, but it is the option to set the day you want your `.ts` to run under Node's native type stripping without a build step. The replacements are ordinary: a union of string literals or a `const` object instead of an `enum`, a module instead of a `namespace`, an explicit field and assignment instead of a parameter property. The modules [[enums-and-const]] and [[namespaces]] show those forms. See `TS1294` and the fix is always "write the erasable version".

```quiz
id: defaults-erasable
question: "With `erasableSyntaxOnly: true`, the compiler reports `TS1294: This syntax is not allowed` on an `enum`. Why is an `enum` disallowed, when a `type` or `interface` is fine?"
options:
  - text: "An `enum` emits a real runtime object, which a type-stripping runtime cannot produce by erasure; `type`/`interface` are purely type-level and erase to nothing"
    correct: true
  - "`enum` is removed from the language in TypeScript 7"
  - "`erasableSyntaxOnly` disables all class and object syntax, enums included"
  - "The `enum` is syntactically invalid regardless of the flag"
explain: "`erasableSyntaxOnly` permits only syntax that disappears when types are erased. `enum`, value `namespace`, and parameter properties all generate JavaScript, so a runtime that merely strips types has nothing to run. Type-only constructs erase cleanly, so they are allowed."
```

```mistakes
- **Assuming an upgrade is behaviour-free because you changed no code.** Moved defaults — strictness on, `types: []` — can surface errors on untouched source. That is the upgrade working as intended; read each error and fix the code or set the default back deliberately.
- **Reaching for `strict: false` as the first move.** It silences the checks that catch the most bugs. For a staged migration it is defensible as a temporary step; as a permanent setting it throws away most of what TypeScript is for.
- **Turning on `erasableSyntaxOnly` and expecting your enums to keep working.** They will not — that is the point. Enable it only when you intend to run `.ts` under a type-stripper, and migrate `enum`/`namespace`/parameter-properties to their erasable forms first.
- **Forgetting that `types: []` hides Node globals.** If `process` or `Buffer` suddenly errors after an upgrade, you need `"types": ["node"]` (and `@types/node` installed). The globals did not vanish; they stopped loading unasked.
```

## Practice

```task
id: defaults-fix-strict
title: Fix code the strict default now rejects
goal: |
  Work in `~/lab/defaults/strict`. A `profile.ts` has a function that reads an
  optional property without guarding it, so `tsc` reports `TS18048` under the
  strict default. Fix the code — keep strictness on — so the module compiles clean.
  Do not add `strict: false`; guard the optional value instead.

  A check that compiles the project should print:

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
  - '`displayName` is optional, so it may be `undefined`; the strict default forbids using it unguarded.'
  - 'Provide a fallback with `??`, e.g. `(a.displayName ?? a.id).trim()`.'
  - 'Leave the config strict — do not add `strict: false`.'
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
  Still in `~/lab/defaults`, a file `~/lab/defaults/erase/level.ts` uses an `enum`,
  and the project sets `erasableSyntaxOnly: true`, so `tsc` reports `TS1294`.
  Replace the `enum` with an erasable equivalent — a union of string literals plus a
  `const` object, or a plain `const` object `as const` — so the file compiles under
  the flag while `level.ts` still exports a `Level` type and a `levels` value.

  A check that compiles the project should print:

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
  - 'No `enum`, `namespace`, or parameter property may remain — those are what `TS1294` rejects.'
  - 'Compile with `tsc -p tsconfig.json`; it should print nothing and exit 0.'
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
