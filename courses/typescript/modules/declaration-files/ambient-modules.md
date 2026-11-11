---
id: ambient-modules
title: "Ambient modules"
summary: "An ambient module declaration — `declare module \"name\"` — gives a type to an import the compiler cannot otherwise resolve: an untyped package, or a non-code asset like a stylesheet that a bundler will turn into a value. This lesson triggers the two errors you get without one — `TS2307` for an unresolvable specifier and `TS7016` for an untyped package — then writes a wildcard `declare module \"*.css\"` and a named `declare module \"pico-id\"` and watches both imports type-check."
minutes: 27
objectives:
  - "Explain what an ambient module declaration provides"
  - "Resolve a non-code import with a wildcard `declare module \"*.ext\"`"
  - "Type an untyped package with a named `declare module \"pkg\"`"
  - "Read the `TS2307` and `TS7016` errors that call for one"
  - "Know an ambient module types the import but does not provide its runtime"
sources:
  - title: "TypeScript Handbook: Modules — Ambient modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
  - title: "TypeScript Handbook: Type declarations"
    url: https://www.typescriptlang.org/docs/handbook/2/type-declarations.html
  - title: "TypeScript error TS7016"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
resources:
  - title: "TypeScript Handbook: Module .d.ts template"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/module-d-ts.html
    kind: docs
    note: "The shape of a module declaration for a package you do not own — default export, named exports, overloaded calls. The reference for the named form in this lesson; writing a full one is [[typing-an-untyped-library]]."
  - title: "TypeScript Handbook: Module resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#module-resolution
    kind: reference
    note: "Why an import fails to resolve in the first place — the search the compiler runs before it gives up with TS2307 or TS7016. Background for knowing when an ambient module is the right fix versus a missing `@types` package."
---

## An import the compiler cannot place

A module specifier is a string: `import x from "./styles.css"`, `import { makeId } from "pico-id"`. For the import to type-check, the compiler has to find a *type* for that string — a `.ts`, a `.d.ts`, or an `@types` package. When it cannot, the import is an error, even if the file or package is really there at runtime. An **ambient module** declaration is how you hand the compiler the missing type: `declare module "<specifier>" { ... }`.

Two situations call for one. The first is a non-code asset that a bundler turns into a value — a stylesheet, an image, an SVG. The compiler has no idea what `import "./styles.css"` should be, because `.css` is not TypeScript. Make a real stylesheet and import it:

```console runnable
$ mkdir -p ~/lab/declaration-files/ambient

$ cd ~/lab/declaration-files/ambient

$ cat > styles.css <<'EOF'
.card { padding: 1rem; }
EOF

$ cat > app.ts <<'EOF'
import styles from "./styles.css"

console.log(styles.card)
EOF

$ tsc --noEmit app.ts
app.ts(1,20): error TS2307: Cannot find module './styles.css' or its corresponding type declarations.
```

`TS2307: Cannot find module './styles.css' or its corresponding type declarations.` The file is right there, but the compiler has no type for a `.css` import. A bundler like esbuild or Vite would turn that import into an object of class names at build time — the compiler just needs to be told its shape.

## A wildcard for a whole extension

You rarely want to declare each `.css` file by name. A **wildcard** ambient module — a specifier with a `*` — matches every import whose string fits the pattern. One declaration covers every stylesheet in the project. Write it into a `.d.ts` and compile both files together:

```console runnable
$ cat > assets.d.ts <<'EOF'
declare module "*.css" {
  const classes: Record<string, string>
  export default classes
}
EOF

$ tsc --noEmit app.ts assets.d.ts
```

No errors — exit zero, nothing printed. The `declare module "*.css"` says "any import ending in `.css` has a default export that is a `Record<string, string>`," so `import styles from "./styles.css"` now resolves and `styles.card` is a `string`. That one declaration types every `.css` import in the whole program. The same pattern types `"*.svg"`, `"*.png"`, `"*.json"` — whatever your bundler lets you import.

```quiz
id: ambient-wildcard
question: "What does a wildcard ambient module `declare module \"*.svg\"` apply to?"
options:
  - text: "Every import whose specifier ends in `.svg` — one declaration covers them all"
    correct: true
  - "Only a file literally named `*.svg`"
  - "Only the first `.svg` imported in each file"
  - "Nothing — wildcards are not allowed in `declare module`"
explain: "A `*` in an ambient module specifier is a wildcard. `declare module \"*.svg\"` matches any import ending in `.svg`, so a single declaration types every SVG import in the project."
```

## A name for an untyped package

The second situation is a real package that ships JavaScript but no types — no bundled `.d.ts` and no `@types` package. Say a tiny id generator sits in `node_modules` with only an `index.js`:

```console
$ cat node_modules/pico-id/package.json
{ "name": "pico-id", "version": "1.0.0", "main": "index.js" }

$ cat node_modules/pico-id/index.js
function makeId(prefix) {
  return prefix + "_" + Math.random().toString(36).slice(2, 8)
}
module.exports = { makeId }
```

Import it from a `.ts` file and the compiler finds the JavaScript but no type for it:

```console
$ cat > emit.ts <<'EOF'
import { makeId } from "pico-id"
console.log(makeId("user"))
EOF

$ tsc emit.ts
emit.ts(1,24): error TS7016: Could not find a declaration file for module 'pico-id'. '/home/learner/lab/declaration-files/ambient/node_modules/pico-id/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/pico-id` if it exists or add a new declaration (.d.ts) file containing `declare module 'pico-id';`
```

`TS7016` is the untyped-package error, and it is unusually helpful: it points at the `.js` it found, tells you it is falling back to `any`, and names the two fixes — install `@types/pico-id` if someone has published one, or write your own ambient declaration. Take the second path. A **named** ambient module gives the package a type:

```console
$ cat > pico-id.d.ts <<'EOF'
declare module "pico-id" {
  export function makeId(prefix: string): string
}
EOF

$ tsc --noEmit emit.ts pico-id.d.ts
```

The declaration vanishes the error. `import { makeId } from "pico-id"` now resolves to a function `(prefix: string) => string`, and the call type-checks. Notice what the declaration did *not* do: it did not provide `makeId`. The real function still comes from `node_modules/pico-id/index.js` at runtime — the ambient module only described its type so your calls could be checked. Types and runtime are two separate halves here, exactly as with the `declare` keyword in the last lesson.

```quiz
id: ambient-named
question: "You import an untyped package and get `TS7016`. You write `declare module \"the-pkg\" { export function run(): void }`. What have you changed?"
options:
  - text: "The import now type-checks against the types you wrote; the runtime still comes from the package's own JavaScript"
    correct: true
  - "TypeScript now bundles the package's implementation"
  - "The package's real functions are replaced by your declarations"
  - "The package will only work if you also delete its `index.js`"
explain: "An ambient module declaration supplies types only. It silences `TS7016` and lets your calls be checked, but the actual code still comes from the package at runtime. If your declared types do not match the real API, you will type-check against a lie."
```

```mistakes
- **Writing an ambient module when an `@types` package exists.** Check for `@types/<name>` first — a maintained one is more complete and correct than a declaration you write by hand. The `TS7016` message names this option first for a reason.
- **Letting the declared types drift from the real API.** An ambient module is an unchecked promise about someone else's code. If you declare `run(): void` but it actually returns a string, nothing warns you — you have typed against a fiction.
- **Expecting the declaration to provide behavior.** It supplies types only. The runtime value must still come from the package or the bundler; a `declare module` with no real module behind it type-checks and then fails to run.
- **Using a named declaration where a wildcard fits.** For a whole class of assets — every `.css`, every `.svg` — one `declare module \"*.css\"` beats one declaration per file.
```

## Practice

```task
id: ambient-wildcard-asset
title: Type an asset import with a wildcard module
goal: |
  Work in `~/lab/declaration-files/ambient-task`. An `icon.svg` already exists and `page.ts` imports it with `import iconUrl from "./icon.svg"`. Write `svg.d.ts` with a wildcard ambient module `declare module "*.svg"` whose default export is a `string`, so `page.ts` type-checks.

  Compiling `page.ts` with your declaration should succeed and print:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/ambient-task
  cat > /home/learner/lab/declaration-files/ambient-task/icon.svg <<'EOF'
  <svg xmlns="http://www.w3.org/2000/svg"></svg>
  EOF
  cat > /home/learner/lab/declaration-files/ambient-task/page.ts <<'EOF'
  import iconUrl from "./icon.svg"

  console.log("icon at", iconUrl)
  EOF
hints:
  - 'The specifier is a wildcard: `declare module "*.svg"`.'
  - 'Inside, declare a default export of type `string`: `const url: string` then `export default url`.'
  - 'Compile both files: `tsc --noEmit page.ts svg.d.ts`.'
checks:
  - name: The import type-checks with the wildcard module
    run: cd /home/learner/lab/declaration-files/ambient-task && tsc --noEmit page.ts svg.d.ts && echo ok
    expect: ok
  - name: svg.d.ts uses a wildcard module for .svg
    run: cd /home/learner/lab/declaration-files/ambient-task && grep -q 'declare module "\*.svg"' svg.d.ts && echo found
    expect: found
solution: |
  cd ~/lab/declaration-files/ambient-task
  cat > svg.d.ts <<'EOF'
  declare module "*.svg" {
    const url: string
    export default url
  }
  EOF
  tsc --noEmit page.ts svg.d.ts
  echo ok
```

```task
id: ambient-named-package
title: Type an untyped package with a named module
goal: |
  Work in `~/lab/declaration-files/named-task`. An untyped package `tiny-slug` is installed in `node_modules` — it exports a `slugify` function but ships no types, and `run.ts` imports it with `import { slugify } from "tiny-slug"`. Write `tiny-slug.d.ts` with a named ambient module `declare module "tiny-slug"` that declares `slugify(text: string): string`, so `run.ts` type-checks.

  Compiling with your declaration should succeed and print:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/named-task/node_modules/tiny-slug
  cat > /home/learner/lab/declaration-files/named-task/node_modules/tiny-slug/package.json <<'EOF'
  { "name": "tiny-slug", "version": "1.0.0", "main": "index.js" }
  EOF
  cat > /home/learner/lab/declaration-files/named-task/node_modules/tiny-slug/index.js <<'EOF'
  function slugify(text) {
    return text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "")
  }
  module.exports = { slugify }
  EOF
  cat > /home/learner/lab/declaration-files/named-task/run.ts <<'EOF'
  import { slugify } from "tiny-slug"

  console.log(slugify("Hello World"))
  EOF
hints:
  - 'The specifier is the package name exactly: `declare module "tiny-slug"`.'
  - 'Inside, declare the export: `export function slugify(text: string): string`.'
  - 'Compile with `tsc --noEmit run.ts tiny-slug.d.ts` from the task directory.'
checks:
  - name: The untyped import type-checks with the named module
    run: cd /home/learner/lab/declaration-files/named-task && tsc --noEmit run.ts tiny-slug.d.ts && echo ok
    expect: ok
  - name: tiny-slug.d.ts declares the named module
    run: cd /home/learner/lab/declaration-files/named-task && grep -q 'declare module "tiny-slug"' tiny-slug.d.ts && echo found
    expect: found
solution: |
  cd ~/lab/declaration-files/named-task
  cat > tiny-slug.d.ts <<'EOF'
  declare module "tiny-slug" {
    export function slugify(text: string): string
  }
  EOF
  tsc --noEmit run.ts tiny-slug.d.ts
  echo ok
```
