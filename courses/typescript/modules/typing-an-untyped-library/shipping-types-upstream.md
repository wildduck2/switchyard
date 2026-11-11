---
id: shipping-types-upstream
title: "Shipping types upstream"
summary: "A local `.d.ts` fixes the problem for you; shipping types upstream fixes it for everyone. For a package you author, you generate the declarations from your TypeScript source with `--declaration` and point `package.json`'s `types` field at the result, so consumers resolve the types with no `@types` install at all. For a package you do not own, you add a declaration to DefinitelyTyped, which publishes it as `@types/<name>`. This lesson emits a real `.d.ts` from source, wires up a package whose types resolve from its `types` field, and walks the DefinitelyTyped contribution."
minutes: 26
objectives:
  - "Generate a `.d.ts` from TypeScript source with `--declaration --emitDeclarationOnly`"
  - "Point a package's `types` field at its bundled declaration file"
  - "Confirm a consumer resolves bundled types with no `@types` package"
  - "Describe the DefinitelyTyped contribution flow for a package you do not own"
  - "Choose between bundling types and contributing to DefinitelyTyped"
sources:
  - title: "TypeScript Handbook: Publishing declaration files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
  - title: "TSConfig reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
  - title: "DefinitelyTyped repository"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
resources:
  - title: "TSConfig reference: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
    kind: reference
    note: "Emit the `.d.ts` files without the `.js` — exactly what you want when a bundler builds your JavaScript and you only need the compiler for types."
  - title: "npm docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
    kind: docs
    note: "The manifest fields that matter for shipping types — `types`/`typings`, `main`, `exports` — and how a published package declares where its declarations live."
---

## Two ways to give consumers types

There are two durable fixes for an untyped dependency, both better than a local `.d.ts` that only you benefit from:

- **Bundle the types in the package** — when you author it, or can send a pull request. The package ships its own `.d.ts` and declares where it is, so every consumer gets types with no extra install.
- **Contribute to DefinitelyTyped** — when it is someone else's package and bundling is not an option. You add a declaration to the DefinitelyTyped repository, and it is published as `@types/<name>` for everyone.

The first is the modern default and the one to prefer. The second is how the enormous back catalogue of untyped npm packages got typed.

## Generating the declaration from source

If your package is written in TypeScript, you do not hand-write its `.d.ts` — the compiler generates it. `--declaration` turns on declaration emit, and `--emitDeclarationOnly` writes just the `.d.ts`, leaving the `.js` to your bundler or a separate build:

```console runnable
$ mkdir -p ~/lab/typing-an-untyped-library/shipping

$ cd ~/lab/typing-an-untyped-library/shipping

$ cat > shape.ts <<'EOF'
export function area(r: number): number {
  return Math.PI * r * r
}
EOF

$ tsc --declaration --emitDeclarationOnly shape.ts

$ cat shape.d.ts
export declare function area(r: number): number;
```

The generated `shape.d.ts` is the public signature with the body stripped — `export declare function area(r: number): number;`. It stays in lockstep with the source because it *is* the source, minus implementation. This is the whole advantage of authoring in TypeScript: the types ship for free and can never drift from the code, unlike a hand-written declaration you must remember to update.

```quiz
id: stu-emit
question: "You author a library in TypeScript and want to ship its declarations. What produces them?"
options:
  - text: "The compiler, with `--declaration` — it emits a `.d.ts` from your source so the types cannot drift from the code"
    correct: true
  - "You hand-write a `.d.ts` to match the source and keep it in sync manually"
  - "You copy the `.ts` files into the package and let consumers compile them"
  - "You submit the package to DefinitelyTyped"
explain: "`--declaration` generates the `.d.ts` from the TypeScript source, so the published types are exactly the source's public signatures. Hand-writing is for libraries whose implementation is plain JavaScript; a TypeScript package generates its types."
```

## Pointing the package at its types

Generating the `.d.ts` is half the job; the package also has to tell the compiler where it is. That is the `types` field in `package.json` (its older spelling is `typings`). Here is a tiny bundled-types package laid out under `node_modules`, the way an installed dependency would be:

```console runnable
$ mkdir -p node_modules/greet

$ cat > node_modules/greet/package.json <<'EOF'
{
  "name": "greet",
  "version": "1.0.0",
  "main": "index.js",
  "types": "index.d.ts"
}
EOF

$ cat > node_modules/greet/index.js <<'EOF'
exports.greet = function (name) {
  return "Hello, " + name
}
EOF

$ cat > node_modules/greet/index.d.ts <<'EOF'
export declare function greet(name: string): string
EOF
```

`"types": "index.d.ts"` names the declaration beside the entry point. Now a consumer imports the package by name, and the compiler finds the bundled types with no `@types` install:

```console runnable
$ cat > consumer.ts <<'EOF'
import { greet } from "greet"

console.log(greet("Ada"))
EOF

$ tsc --noEmit consumer.ts

$ echo "exit $?"
exit 0
```

The import type-checks because the compiler read `greet`'s `package.json`, saw the `types` field, and loaded `index.d.ts`. And it runs:

```console runnable
$ tsx consumer.ts
Hello, Ada
```

Modern packages increasingly use the `exports` field instead, with a `"types"` condition per entry point, which lets the types differ between a package's ESM and CommonJS builds. The mechanics of that — and of publishing the package to npm — are the subject of [[publishing-a-package]]. The principle is the same: a resolvable `types` entry is what turns a `TS7016` for your consumers into types that just work.

```quiz
id: stu-types-field
question: "Your package ships a correct `index.d.ts`, but consumers still get `TS7016`. What is the most likely cause?"
options:
  - text: "The `package.json` has no `types` (or `typings`) field pointing at the declaration, so the compiler never finds it"
    correct: true
  - "The `.d.ts` needs to be named `types.d.ts` to be recognized"
  - "Consumers must also install `@types/<your-package>`"
  - "Declaration files cannot be published to npm"
explain: "The compiler locates a package's bundled types through the `types`/`typings` field in `package.json` (or a `types` condition in `exports`), or a top-level `index.d.ts` by convention. Without one of those, the shipped `.d.ts` is invisible and the import is `TS7016`."
```

## Contributing to DefinitelyTyped

When the package is not yours and the author will not bundle types, DefinitelyTyped is the route. It is one GitHub repository, and each package's types live in a `types/<name>/` folder containing a handful of files:

```text
types/
  leftpad/
    index.d.ts          the declarations, written by hand
    leftpad-tests.ts    usage that exercises the types (the "test")
    tsconfig.json       the compile settings for this package
    package.json        the @types package metadata and version
```

The `index.d.ts` is the declaration you would otherwise keep locally. The `*-tests.ts` file is not a runtime test — it is TypeScript code that *uses* the types the way a consumer would, and it must type-check, which is how a reviewer confirms the declarations are usable and catches regressions. You open a pull request adding the folder; once it merges, a bot publishes the folder to npm as `@types/<name>` and keeps it updated. The payoff is exactly the `npm i -D @types/<name>` workflow from [[declaration-files]] — you are adding the package that command installs.

The choice between the two routes:

- **Bundle** when you author the package or can get a PR merged. Types that ship with the code never go stale and need no second package.
- **DefinitelyTyped** when the package is untyped, unmaintained for types, or its author declines to bundle. It is the only way to type a dependency you do not control so that everyone benefits.

```mistakes
- **Shipping a `.d.ts` with no `types` field.** The file is in the package but the compiler never looks at it. Add `"types"` to `package.json`, or place the declaration at the conventional `index.d.ts`.
- **Hand-writing declarations for a TypeScript package.** They drift from the source the first time someone edits the code. Generate them with `--declaration` so they are always exact.
- **Adding types to DefinitelyTyped for a package that already bundles them.** You create a conflicting `@types` package. Check whether the library ships its own types first; only untyped packages belong in DefinitelyTyped.
- **Forgetting the `*-tests.ts` file in a DefinitelyTyped contribution.** Without usage that type-checks, reviewers cannot confirm the declarations work, and the PR will not be accepted. The test file is how the types are validated.
```

## Practice

```task
id: stu-emit-dts
title: Generate a declaration from source
goal: |
  Work in `~/lab/typing-an-untyped-library/shipping`. Write `mathlib.ts` exporting `export function double(n: number): number { return n * 2 }`. Emit only its declaration with `tsc --declaration --emitDeclarationOnly mathlib.ts`, and confirm `mathlib.d.ts` contains the stripped signature `export declare function double(n: number): number;`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/shipping
hints:
  - 'Use both flags: `--declaration --emitDeclarationOnly`.'
  - 'The emitted file is `mathlib.d.ts` beside the source.'
  - 'The signature in it is `export declare function double(n: number): number;`.'
checks:
  - name: The declaration is emitted with the stripped signature
    run: 'cd /home/learner/lab/typing-an-untyped-library/shipping && tsc --declaration --emitDeclarationOnly mathlib.ts && grep -q ''export declare function double(n: number): number;'' mathlib.d.ts && echo ok'
    expect: ok
  - name: Only the declaration was emitted, not the JS
    run: cd /home/learner/lab/typing-an-untyped-library/shipping && test ! -f mathlib.js && echo nojs
    expect: nojs
solution: |
  cd ~/lab/typing-an-untyped-library/shipping
  cat > mathlib.ts <<'EOF'
  export function double(n: number): number {
    return n * 2
  }
  EOF
  tsc --declaration --emitDeclarationOnly mathlib.ts
  cat mathlib.d.ts
```

```task
id: stu-resolve-types
title: Resolve types from a package's types field
goal: |
  Still in `~/lab/typing-an-untyped-library/shipping`, create a package under `node_modules/tiny`: a `package.json` with `"main": "index.js"` and `"types": "index.d.ts"`, an `index.js` with `exports.len = function (s) { return s.length }`, and an `index.d.ts` with `export declare function len(s: string): number`. Then `use-tiny.ts` that imports `len` from `"tiny"` and prints `len("hello")`.

  The output must be:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/shipping/node_modules/tiny
hints:
  - 'The `types` field in `package.json` must point at `index.d.ts`.'
  - 'Import by the bare package name: `import { len } from "tiny"`.'
  - 'Run with `tsx use-tiny.ts`.'
checks:
  - name: The bundled types let it type-check with no @types
    run: cd /home/learner/lab/typing-an-untyped-library/shipping && tsc --noEmit use-tiny.ts && echo clean
    expect: clean
  - name: It runs
    run: cd /home/learner/lab/typing-an-untyped-library/shipping && tsx use-tiny.ts
    expect: '5'
  - name: The package declares its types field
    run: cd /home/learner/lab/typing-an-untyped-library/shipping && grep -q '"types"' node_modules/tiny/package.json && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-an-untyped-library/shipping
  mkdir -p node_modules/tiny
  cat > node_modules/tiny/package.json <<'EOF'
  {
    "name": "tiny",
    "version": "1.0.0",
    "main": "index.js",
    "types": "index.d.ts"
  }
  EOF
  cat > node_modules/tiny/index.js <<'EOF'
  exports.len = function (s) {
    return s.length
  }
  EOF
  cat > node_modules/tiny/index.d.ts <<'EOF'
  export declare function len(s: string): number
  EOF
  cat > use-tiny.ts <<'EOF'
  import { len } from "tiny"

  console.log(len("hello"))
  EOF
  tsc --noEmit use-tiny.ts
  tsx use-tiny.ts
```
