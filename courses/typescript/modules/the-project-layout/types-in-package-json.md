---
id: types-in-package-json
title: "types in package.json"
summary: "A package ships JavaScript to run and declarations to type-check, and the manifest is what connects a consumer's compiler to the right `.d.ts`. The `types` field names that file directly; an `exports` map does it per entry with a `types` condition that must be listed first; and `typesVersions` lets one package serve different declarations to different TypeScript versions. This lesson points a real package at its types, watches a consumer resolve them with no `@types` install, and sees the `TS7016` you get when the pointer is missing."
minutes: 24
objectives:
  - "Point the compiler at a package's declarations with the `types` field"
  - "Resolve a package's types through an `exports` `types` condition"
  - "Explain why the `types` condition must precede runtime conditions"
  - "Recognize `typesVersions` and what problem it solves"
  - "Diagnose a `TS7016` caused by a missing types pointer"
sources:
  - title: "TypeScript Handbook: Publishing — including declarations"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
  - title: "TypeScript Handbook: Modules reference — package.json exports and types"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-exports
  - title: "npm docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
resources:
  - title: "TSConfig reference: typesVersions"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html#version-selection-with-typesversions
    kind: docs
    note: "How one package ships different declarations per compiler version — the `typesVersions` map of a version range to a path-rewrite, for a library whose types use features only newer TypeScript understands."
  - title: "TypeScript: customizing module resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-types-and-typings
    kind: reference
    note: "The precedence the compiler uses to locate a package's declarations: a `types` condition in `exports`, then the top-level `types`/`typings` field, then a conventional `index.d.ts`."
---

## Two payloads, one manifest

A published package carries two things a consumer needs: the JavaScript that runs, and the declarations that type-check. The runtime finds the JavaScript through `main` or `exports`. The compiler needs its own pointer to the `.d.ts`, because a declaration file emits no code and is never loaded at runtime — it exists only for `tsc`. The manifest is where that pointer lives.

The compiler looks in a fixed order: a `types` condition inside `exports`, then the top-level `types` (or its older spelling `typings`) field, then a conventional `index.d.ts` sitting beside the entry. The first one it finds wins. Miss all three and the import is untyped — the `TS7016` from [[typing-an-untyped-library]].

## The types field

The direct way is the top-level `types` field, naming the declaration beside the entry point. Here is a package laid out as an installed dependency, with a `types` field pointing at its `.d.ts`:

```console runnable
$ mkdir -p ~/lab/the-project-layout/types-demo/node_modules/palette

$ cd ~/lab/the-project-layout/types-demo

$ cat > node_modules/palette/package.json <<'EOF'
{
  "name": "palette",
  "version": "1.0.0",
  "main": "index.js",
  "types": "index.d.ts"
}
EOF

$ cat > node_modules/palette/index.js <<'EOF'
exports.pick = function (name) {
  return name === "duck" ? "#f5c542" : "#000000"
}
EOF

$ cat > node_modules/palette/index.d.ts <<'EOF'
export declare function pick(name: string): string
EOF
```

Now a consumer imports the package and the compiler finds its types with no `@types` install at all:

```console runnable
$ cat > consumer.ts <<'EOF'
import { pick } from "palette"

const color: string = pick("duck")
console.log(color)
EOF

$ tsc --noEmit consumer.ts

$ echo "exit $?"
exit 0
```

`tsc` is silent and exits `0`: it read `palette`'s `package.json`, saw `"types": "index.d.ts"`, loaded the declaration, and checked `pick("duck")` against the signature `pick(name: string): string`. The call returns `string`, so `const color: string` is satisfied. No configuration, no separate types package — the `types` field did the whole job.

```quiz
id: tpj-resolution-order
question: "In what order does the compiler look for a package's declarations?"
options:
  - text: "A `types` condition in `exports`, then the top-level `types`/`typings` field, then a conventional `index.d.ts`"
    correct: true
  - "Always a top-level `index.d.ts` first, ignoring the manifest"
  - "Only the `main` field — types live beside the runtime entry"
  - "An installed `@types/<name>` package always takes precedence"
explain: "The compiler checks `exports` for a `types` condition first, then the top-level `types`/`typings` field, then a conventional `index.d.ts`. The first match wins. A missing pointer across all three is what produces `TS7016`."
```

## The exports types condition

When a package uses an `exports` map, the types pointer moves inside it, as a `types` condition per entry. This is more precise than the top-level field: a dual-format package can hand different declarations to its ESM and CommonJS builds. The ordering rule from the previous lesson applies with full force here — `types` must be listed **first**, because `exports` is first-match-wins and a runtime condition would otherwise match before the compiler reached the types:

```console
{
  "name": "palette",
  "version": "1.0.0",
  "exports": {
    ".": {
      "types": "./index.d.ts",
      "import": "./index.mjs",
      "require": "./index.cjs"
    }
  }
}
```

The compiler, resolving `import "palette"`, walks the conditions and stops at `types` → `./index.d.ts`. A bundler or Node, resolving the same import at runtime, skips `types` (it is not a runtime condition) and stops at `import` → `./index.mjs`. One entry, the right file for each tool. How the compiler itself walks these conditions — and the `moduleResolution` setting it needs to honour `exports` at all — is [[module-resolution]]'s subject.

## typesVersions for older compilers

Occasionally a package's declarations use type-system features that only newer TypeScript versions understand, and shipping them to an old compiler would be a wall of errors. `typesVersions` solves that: it maps a TypeScript version range to a different set of declaration paths, so the package can serve, say, modern `.d.ts` to TypeScript 5+ and a simpler set to everything older.

```console
{
  "name": "palette",
  "version": "1.0.0",
  "types": "index.d.ts",
  "typesVersions": {
    ">=5.0": { "*": ["ts5/*"] }
  }
}
```

A consumer on TypeScript 5 or newer gets the declarations under `ts5/`; an older compiler falls back to the top-level `types`. It is a niche field — most packages never need it — but when you see it, this is what it does. For a package you are writing fresh against TypeScript 7, you will almost never reach for it.

## When the pointer is missing

Drop the `types` field (and ship no `index.d.ts`), and the compiler has nothing to load. The import still resolves to JavaScript, but with no declarations the compiler refuses the implicit `any`:

```console runnable
$ mkdir -p node_modules/swatch

$ cat > node_modules/swatch/package.json <<'EOF'
{
  "name": "swatch",
  "version": "1.0.0",
  "main": "index.js"
}
EOF

$ cat > node_modules/swatch/index.js <<'EOF'
exports.hex = function (name) {
  return "#123456"
}
EOF

$ cat > untyped.ts <<'EOF'
import { hex } from "swatch"

console.log(hex("duck"))
EOF

$ tsc --noEmit untyped.ts
untyped.ts(1,21): error TS7016: Could not find a declaration file for module 'swatch'. '/home/learner/lab/the-project-layout/types-demo/node_modules/swatch/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/swatch` if it exists or add a new declaration (.d.ts) file containing `declare module 'swatch';`
```

`swatch` has a `main` but no `types` and no `index.d.ts`, so the compiler found the code and no declaration: `TS7016`. The fix is the one this lesson is about — add a `types` field (or a `types` condition in `exports`) pointing at a real `.d.ts`, or, for a dependency you do not own, install its `@types` package or write a declaration, as [[typing-an-untyped-library]] covered. Generating that `.d.ts` from your own source is covered later in this module and in [[building-and-bundling]].

```quiz
id: tpj-missing-pointer
question: "Your package ships a correct `index.d.ts`, but consumers get `TS7016`. The manifest has `main` but no `types` field and no `exports`. What is wrong?"
options:
  - text: "Nothing points the compiler at the `.d.ts` — add a `types` field (or name it `index.d.ts` beside the entry so the convention finds it)"
    correct: true
  - "The `.d.ts` must be listed in `main`"
  - "Consumers must install `@types/your-package` as well"
  - "Declaration files cannot be resolved from `node_modules`"
explain: "A shipped declaration the manifest never points at is invisible. Add a `types` field (or a `types` condition in `exports`), or place the file as a conventional `index.d.ts` next to the entry so the fallback picks it up."
```

```mistakes
- **Shipping a `.d.ts` with no `types` pointer.** The compiler never finds it; consumers get `TS7016`. Point `types` at it, or use the `index.d.ts` convention.
- **Putting `types` after `import`/`require` in an `exports` entry.** First match wins, so a runtime condition resolves before the compiler reaches `types`. List `types` first.
- **Pointing `types` at a `.ts` source file.** Ship a built `.d.ts`; a consumer should not compile your source. Generate it with `--declaration`.
- **Reaching for `typesVersions` by default.** It is for serving older compilers different declarations — a rare need. A single modern `.d.ts` is enough for almost every package.
```

## Practice

```task
id: tpj-point-at-types
title: Point a package at its declarations
goal: |
  Work in `~/lab/the-project-layout/types-task`. Build a package `clock` under `node_modules/clock` with `index.js` (exporting a `now` function), `index.d.ts` declaring `now(): string`, and a `package.json` whose `types` field points at the declaration.

  Then write `app.ts` that imports `now` from `clock` and assigns its result to a `const stamp: string`. Confirm the consumer type-checks cleanly.

  `tsc --noEmit app.ts` must print nothing and exit `0`; make the last command print:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/types-task/node_modules/clock
hints:
  - 'The manifest needs `"types": "index.d.ts"` beside `"main": "index.js"`.'
  - 'The declaration is `export declare function now(): string`.'
  - 'A clean `tsc --noEmit` prints nothing; chain `&& echo clean` to prove it.'
checks:
  - name: The manifest points at the declaration
    run: cd /home/learner/lab/the-project-layout/types-task && node -e "console.log(require('./node_modules/clock/package.json').types)"
    expect: index.d.ts
  - name: The consumer type-checks against the package types
    run: cd /home/learner/lab/the-project-layout/types-task && tsc --noEmit app.ts && echo clean
    expect: clean
solution: |
  mkdir -p ~/lab/the-project-layout/types-task/node_modules/clock
  cd ~/lab/the-project-layout/types-task
  cat > node_modules/clock/package.json <<'EOF'
  {
    "name": "clock",
    "version": "1.0.0",
    "main": "index.js",
    "types": "index.d.ts"
  }
  EOF
  cat > node_modules/clock/index.js <<'EOF'
  exports.now = function () {
    return "12:00"
  }
  EOF
  cat > node_modules/clock/index.d.ts <<'EOF'
  export declare function now(): string
  EOF
  cat > app.ts <<'EOF'
  import { now } from "clock"

  const stamp: string = now()
  console.log(stamp)
  EOF
  tsc --noEmit app.ts && echo clean
```
