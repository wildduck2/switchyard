---
id: types-in-package-json
title: "types in package.json"
summary: "A package ships JavaScript to run and declarations to type-check, and the manifest connects the compiler of a project that installs it to the right `.d.ts`. The `types` field names that file directly. An `exports` map does it for each entry with a `types` condition that must be listed first. `typesVersions` lets one package serve different declarations to different TypeScript versions. This lesson points a real package at its types, watches a project resolve them with no `@types` install and shows the `TS7016` that you get when the pointer is missing."
minutes: 24
objectives:
  - "Point the compiler at the declarations of a package with the `types` field"
  - "Resolve the types of a package through a `types` condition in `exports`"
  - "Explain why the `types` condition must precede runtime conditions"
  - "Recognize `typesVersions` and what problem it solves"
  - "Diagnose a `TS7016` caused by a missing types pointer"
sources:
  - title: "TypeScript Handbook: Publishing"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
  - title: "TypeScript Handbook: Modules Reference, package.json exports"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-exports
  - title: "npm Docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
resources:
  - title: "TypeScript Handbook: Version Selection with typesVersions"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html#version-selection-with-typesversions
    kind: docs
    note: "How one package ships different declarations for each compiler version. `typesVersions` maps a version range to a rewritten path, for a library whose types use features that only newer TypeScript understands."
  - title: "TypeScript Handbook: Modules Reference, types and typings"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-types-and-typings
    kind: reference
    note: "The order that the compiler uses to find the declarations of a package. A `types` condition in `exports` comes first, then the top-level `types` or `typings` field, then a `.d.ts` that follows the naming convention."
---

## Two payloads, one manifest

A published package carries two things that a project needs, the JavaScript that runs and the declarations that type-check. The runtime finds the JavaScript through `main` or `exports`. The compiler needs its own pointer to the `.d.ts`, because a declaration file emits no code and is never loaded at runtime. It exists only for `tsc`, and the manifest is where its pointer lives.

The compiler looks in a fixed order. A `types` condition inside `exports` comes first. Next is the top-level `types` field, or `typings`, its older spelling. Last is a `.d.ts` beside the `main` file or an `index.d.ts` at the root of the package. The first one it finds wins. Miss all three, and the import has no types, which is the `TS7016` from [[typing-an-untyped-library]].

## The types field

The direct way is the top-level `types` field, which names the declaration file. Here is a package laid out as an installed dependency, with a `types` field pointing at its `.d.ts`:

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

These commands print nothing. They write the manifest, the JavaScript and the declaration into `node_modules/palette`. Now a project imports the package, and the compiler finds its types with no `@types` install at all:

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

`tsc` prints nothing, and `echo` prints `exit 0`. The compiler read the `package.json` of `palette`, saw `"types": "index.d.ts"`, loaded the declaration and checked `pick("duck")` against the signature `pick(name: string): string`. The call returns `string`, so `const color: string` is satisfied. There is no configuration and no separate types package, because the `types` field did the whole job.

```quiz
id: tpj-resolution-order
question: "In what order does the compiler look for the declarations of a package?"
options:
  - text: "A `types` condition in `exports`, then the `types` field, then a `.d.ts` by convention, because the first match wins"
    correct: true
  - "A top-level `index.d.ts` first, because the compiler ignores the manifest"
  - "The `main` field only, because types always live beside the runtime entry"
  - "An installed `@types/<name>` package first, because it always takes precedence"
explain: "The compiler checks `exports` for a `types` condition first, then the top-level `types` or `typings` field, then a `.d.ts` beside `main` or an `index.d.ts` at the root. The first match wins. When all three are missing, you get `TS7016`."
```

## The exports types condition

When a package uses an `exports` map, the types pointer moves inside it, as a `types` condition for each entry. This is more precise than the top-level field, because a package with two formats can hand different declarations to its ESM and CommonJS builds. The ordering rule from the previous lesson matters most here. `types` must be listed first, because `exports` takes the first match, and a runtime condition would otherwise match before the compiler reached the types:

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

When the compiler resolves `import "palette"`, it walks the conditions and stops at `types`, which points to `./index.d.ts`. When a bundler or Node resolves the same import at runtime, it skips `types`, because that is not a runtime condition, and stops at `import`, which points to `./index.mjs`. One entry gives the right file to each tool. [[module-resolution]] covers how the compiler walks these conditions and the `moduleResolution` setting that it needs to read `exports` at all.

## typesVersions for older compilers

Sometimes the declarations of a package use type features that only newer TypeScript versions understand, and an old compiler would report a wall of errors. `typesVersions` solves that. It maps a TypeScript version range to a different set of declaration paths, so the package can serve modern `.d.ts` files to TypeScript 5 and later and a simpler set to everything older.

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

A project on TypeScript 5 or newer gets the declarations under `ts5/`, and an older compiler falls back to the top-level `types`. Most packages never need this field, but when you see it, this is what it does. For a new package written against TypeScript 7, you will almost never use it.

## When the pointer is missing

Drop the `types` field and ship no `index.d.ts`, and the compiler has nothing to load. The import still resolves to JavaScript, but with no declarations, the compiler refuses the implicit `any`:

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

The error at (1,21) points at the `"swatch"` specifier. The message gives the path of the JavaScript file that the compiler did find, and the indented second line suggests the two usual fixes. `swatch` has a `main` but no `types` and no `index.d.ts`, so the compiler found the code and no declaration, which is `TS7016`. The fix is the subject of this lesson. Add a `types` field, or a `types` condition in `exports`, that points at a real `.d.ts`. For a dependency that you do not own, install its `@types` package or write a declaration, as [[typing-an-untyped-library]] covered. A later lesson in this module and [[building-and-bundling]] cover generating that `.d.ts` from your own source.

```quiz
id: tpj-missing-pointer
question: "Your package ships a correct `.d.ts` in a `types` folder, but projects that use it get `TS7016`. The manifest has `main` but no `types` field and no `exports`. What is wrong?"
options:
  - text: "Nothing points the compiler at the `.d.ts`, so add a `types` field or move the file beside `main`"
    correct: true
  - "The `main` field, because it must name the `.d.ts`"
  - "A missing install, because users must install `@types/your-package` as well"
  - "The location, because declaration files cannot be resolved from `node_modules`"
explain: "A shipped declaration that the manifest never points at, and that does not sit where the convention looks, is invisible. Add a `types` field or a `types` condition in `exports`, or place the file beside the `main` file, so that the fallback picks it up."
```

```mistakes
- **Shipping a `.d.ts` with no `types` pointer.** Unless the file sits beside `main`, the compiler never finds it, and projects get `TS7016`. Point `types` at it.
- **Putting `types` after `import` or `require` in an `exports` entry.** The first match wins, so a runtime condition resolves before the compiler reaches `types`. List `types` first.
- **Pointing `types` at a `.ts` source file.** Ship a built `.d.ts`, because a project that installs your package should not compile your source. Generate it with `--declaration`.
- **Reaching for `typesVersions` by default.** It serves different declarations to older compilers, which is a rare need. A single modern `.d.ts` is enough for almost every package.
```

## Practice

```task
id: tpj-point-at-types
title: Point a package at its declarations
goal: |
  Work in `~/lab/the-project-layout/types-task`. Build a package `clock` under `node_modules/clock`. It has an `index.js` that exports a `now` function, an `index.d.ts` that declares `now(): string` and a `package.json` whose `types` field points at the declaration.

  Then write `app.ts` that imports `now` from `clock` and assigns its result to a `const stamp: string`.

  One check reads the `types` field of the manifest, which must be `index.d.ts`. Another runs `tsc --noEmit app.ts`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/types-task/node_modules/clock
hints:
  - 'The manifest needs `"types": "index.d.ts"` beside `"main": "index.js"`.'
  - 'The declaration is `export declare function now(): string`.'
  - 'A clean `tsc --noEmit` prints nothing, so chain `&& echo clean` to prove it.'
checks:
  - name: The manifest points at the declaration
    run: cd /home/learner/lab/the-project-layout/types-task && node -e "console.log(require('./node_modules/clock/package.json').types)"
    expect: index.d.ts
  - name: The importing file type-checks against the package types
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
