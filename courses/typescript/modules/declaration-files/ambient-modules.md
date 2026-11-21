---
id: ambient-modules
title: "Ambient modules"
summary: "An ambient module declaration, written `declare module \"name\"`, gives a type to an import that the compiler cannot resolve on its own. That can be an untyped package or an asset that is not code, such as a stylesheet that a bundler turns into a value. This lesson triggers the two errors that you get without one, `TS2307` for a specifier that the compiler cannot resolve and `TS7016` for an untyped package. It then writes a wildcard `declare module \"*.css\"` and a named `declare module \"pico-id\"` and watches both imports type-check."
minutes: 27
objectives:
  - "Explain what an ambient module declaration provides"
  - "Type an import of an asset with a wildcard `declare module \"*.ext\"`"
  - "Type an untyped package with a named `declare module \"pkg\"`"
  - "Read the `TS2307` and `TS7016` errors that call for one"
  - "Know that an ambient module types the import but does not provide its runtime code"
sources:
  - title: "TypeScript Modules Reference: Ambient Modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
  - title: "TypeScript Handbook: Type Declarations"
    url: https://www.typescriptlang.org/docs/handbook/2/type-declarations.html
  - title: "TSConfig Reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
resources:
  - title: "TypeScript Handbook: Modules .d.ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/module-d-ts.html
    kind: docs
    note: "The shape of a module declaration for a package that you do not own, with default exports, named exports and overloaded calls. It is the reference for the named form in this lesson. [[typing-an-untyped-library]] covers writing a full one."
  - title: "TypeScript Modules Reference: The moduleResolution Compiler Option"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#the-moduleresolution-compiler-option
    kind: reference
    note: "The search that the compiler runs for an import before it gives up with TS2307 or TS7016. It helps you tell when an ambient module is the right fix and when an `@types` package is missing."
---

## An import the compiler cannot place

A module specifier is the string in an import, such as `"./styles.css"` in `import x from "./styles.css"` or `"pico-id"` in `import { makeId } from "pico-id"`. For the import to type-check, the compiler has to find a type for that string in a `.ts` file, a `.d.ts` file or an `@types` package. When it cannot, the import is an error, even if the file or the package is there at runtime. An *ambient module declaration*, written `declare module "<specifier>" { ... }`, gives the compiler the missing type.

Two situations call for one. The first is an asset that is not code, such as a stylesheet, an image or an SVG, which a bundler turns into a value. The compiler does not know what `import "./styles.css"` should be, because `.css` is not TypeScript. Make a real stylesheet and import it:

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

The position `(1,20)` points at the opening quote of the specifier. The file is right there, but the compiler has no type for a `.css` import, so it reports `TS2307`. A bundler such as esbuild or Vite turns that import into an object of class names at build time. The compiler only needs to be told its shape.

## A wildcard for a whole extension

You rarely want to declare each `.css` file by name. A *wildcard module*, an ambient module whose specifier contains a `*`, matches every import whose string fits the pattern. One declaration covers every stylesheet in the project. Write it into a `.d.ts` and compile both files together:

```console runnable
$ cat > assets.d.ts <<'EOF'
declare module "*.css" {
  const classes: Record<string, string>
  export default classes
}
EOF

$ tsc --noEmit app.ts assets.d.ts
```

`tsc` printed nothing, so there are no errors. The `declare module "*.css"` block says that any import ending in `.css` has a default export of type `Record<string, string>`. So `import styles from "./styles.css"` now resolves, and `styles.card` is a `string`. That one declaration types every `.css` import in the program. The same pattern types other assets that your bundler lets you import, such as `"*.svg"` and `"*.png"`.

```quiz
id: ambient-wildcard
question: "What does a wildcard ambient module `declare module \"*.svg\"` apply to?"
options:
  - text: "Every import whose specifier ends in `.svg`, because the `*` matches any text before the extension"
    correct: true
  - "Only a file named `*.svg`, because the specifier is matched letter by letter"
  - "Only the first `.svg` import in each file, because a declaration is used once"
  - "Nothing, because wildcards are not allowed in `declare module`"
explain: "A `*` in an ambient module specifier is a wildcard. `declare module \"*.svg\"` matches any import ending in `.svg`, so a single declaration types every SVG import in the project."
```

## A name for an untyped package

The second situation is a real package that ships JavaScript but no types, with no bundled `.d.ts` and no `@types` package. Make a small id generator in `node_modules` with only a `package.json` and an `index.js`, the way an untyped package arrives from `npm install`:

```console runnable
$ mkdir -p node_modules/pico-id

$ cat > node_modules/pico-id/package.json <<'EOF'
{ "name": "pico-id", "version": "1.0.0", "main": "index.js" }
EOF

$ cat > node_modules/pico-id/index.js <<'EOF'
function makeId(prefix) {
  return prefix + "_" + Math.random().toString(36).slice(2, 8)
}
module.exports = { makeId }
EOF

$ cat node_modules/pico-id/package.json
{ "name": "pico-id", "version": "1.0.0", "main": "index.js" }
```

`"main": "index.js"` tells the compiler and Node which file the package name resolves to. Import it from a `.ts` file, and the compiler finds the JavaScript but no type for it:

```console runnable
$ cat > emit.ts <<'EOF'
import { makeId } from "pico-id"
console.log(makeId("user"))
EOF

$ tsc emit.ts
emit.ts(1,24): error TS7016: Could not find a declaration file for module 'pico-id'. '/home/learner/lab/declaration-files/ambient/node_modules/pico-id/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/pico-id` if it exists or add a new declaration (.d.ts) file containing `declare module 'pico-id';`
```

`TS7016` is the error for an untyped package. It points at the `.js` file that the compiler found and says that the import falls back to `any`. It also names the two fixes, installing `@types/pico-id` if someone has published it or writing your own ambient declaration. The error comes from `noImplicitAny`, which is part of `strict`, and `strict` is on by default. Without it, the import is `any` with no error. Take the second fix. A named ambient module gives the package a type:

```console runnable
$ cat > pico-id.d.ts <<'EOF'
declare module "pico-id" {
  export function makeId(prefix: string): string
}
EOF

$ tsc --noEmit emit.ts pico-id.d.ts
```

`tsc` printed nothing, so the error is gone. `import { makeId } from "pico-id"` now resolves to a function `(prefix: string) => string`, and the call type-checks. The declaration did not provide `makeId`. The real function still comes from `node_modules/pico-id/index.js` at runtime. The ambient module only described its type so that your calls can be checked. The types and the runtime code are two separate halves, as with the `declare` keyword in the previous lesson.

```quiz
id: ambient-named
question: "You import an untyped package and get `TS7016`. You write `declare module \"the-pkg\" { export function run(): void }`. What have you changed?"
options:
  - text: "The import type-checks against the types you wrote, because the declaration adds types while the runtime code still comes from the package"
    correct: true
  - "TypeScript now bundles the implementation of the package, because the declaration links the two"
  - "Your declarations replace the real functions of the package, because they come first in resolution"
  - "The package works only if you also delete its `index.js`, because two definitions would clash"
explain: "An ambient module declaration supplies only types. It removes `TS7016` and lets your calls be checked, but the code still comes from the package at runtime. If your declared types do not match the real API, you type-check against the wrong API."
```

```mistakes
- **Writing an ambient module when an `@types` package exists.** Check for `@types/<name>` first. A maintained one is more complete and more correct than a declaration that you write by hand, which is why the `TS7016` message names it first.
- **Letting the declared types drift from the real API.** An ambient module is an unchecked promise about code that someone else wrote. If you declare `run(): void` but it returns a string, nothing warns you, and your calls are checked against the wrong types.
- **Expecting the declaration to provide behavior.** It supplies only types. The runtime value still has to come from the package or the bundler. A `declare module` with no real module behind it type-checks and then fails to run.
- **Using a named declaration where a wildcard fits.** For a whole group of assets, such as every `.css` or every `.svg` file, one wildcard such as `declare module "*.css"` replaces a declaration for each file.
```

## Practice

```task
id: ambient-wildcard-asset
title: Type an asset import with a wildcard module
goal: |
  Work in `~/lab/declaration-files/ambient-task`. The setup writes `icon.svg` and a `page.ts` that imports it with `import iconUrl from "./icon.svg"`. Write `svg.d.ts` with a wildcard ambient module `declare module "*.svg"` whose default export is a `string`, so that `page.ts` type-checks.

  The check runs `tsc --noEmit page.ts svg.d.ts`, which must report no errors, and then prints `ok`. A second check looks for `declare module "*.svg"` in `svg.d.ts`. The output of the first check must be exactly:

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
  - 'Inside, declare a default export of type `string`, with `const url: string` and then `export default url`.'
  - 'Compile both files with `tsc --noEmit page.ts svg.d.ts`.'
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
  Work in `~/lab/declaration-files/named-task`. The setup installs an untyped package `tiny-slug` in `node_modules`, which exports a `slugify` function but ships no types. It also writes a `run.ts` that imports it with `import { slugify } from "tiny-slug"`. Write `tiny-slug.d.ts` with a named ambient module `declare module "tiny-slug"` that declares `slugify(text: string): string`, so that `run.ts` type-checks.

  The check runs `tsc --noEmit run.ts tiny-slug.d.ts`, which must report no errors, and then prints `ok`. A second check looks for `declare module "tiny-slug"` in `tiny-slug.d.ts`. The output of the first check must be exactly:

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
  - 'The specifier is the exact package name, as in `declare module "tiny-slug"`.'
  - 'Inside, declare the export with `export function slugify(text: string): string`.'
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
