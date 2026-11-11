---
id: writing-a-local-dts
title: "Writing a local .d.ts"
summary: "When no `@types` package exists, you write the declaration yourself — a `.d.ts` file that is pure types and nothing else: `declare` statements, interfaces, and function signatures with no bodies, erased entirely at build time. This lesson writes two kinds by hand: a colocated declaration that matches a local module's base name, and a standalone `declare module \"name\"` block that types a dependency you import by package name, so the compiler accepts an import it could not otherwise resolve."
minutes: 27
objectives:
  - "Write a `.d.ts` containing only `declare` statements and signatures, no implementations"
  - "Match a colocated declaration to its module by base name"
  - "Type a bare-specifier dependency with a `declare module \"name\"` block"
  - "Distinguish `TS7016` (code found, no types) from `TS2307` (module not found at all)"
  - "Understand that a project's `include` picks up ambient `.d.ts` files automatically"
sources:
  - title: "TypeScript Handbook: Declaration Files — Introduction"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
  - title: "TypeScript Handbook: Declaration Files — By Example"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html
  - title: "TypeScript Handbook: Module .d.ts template"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/module-d-ts.html
resources:
  - title: "TypeScript Handbook: Modules — Ambient Modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
    kind: reference
    note: "The precise rules for `declare module \"name\"`: how a bare-specifier declaration is matched to an import, and how wildcard forms like `declare module \"*.css\"` work."
  - title: "TypeScript Handbook: Declaration Files — Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
    kind: docs
    note: "The conventions for hand-written declarations — when to use an interface over a type alias, how to type callbacks, the mistakes that make a `.d.ts` harder to use than the library it describes."
---

## A declaration file is types with the code removed

A `.d.ts` file contains only type information: `declare` statements, interfaces, type aliases, and function or class signatures with no bodies. It never emits anything — the compiler reads it to learn shapes and then drops it. That is exactly what you want for a library whose implementation already exists in JavaScript: you are not rewriting the code, only describing it.

Start from the untyped-dependency error. Here is a local module that exports a *function* (not an object), the common shape for a single-purpose utility:

```console runnable
$ mkdir -p ~/lab/typing-an-untyped-library/local-dts

$ cd ~/lab/typing-an-untyped-library/local-dts

$ cat > slug.js <<'EOF'
module.exports = function (input) {
  return input.toLowerCase().replace(/\s+/g, "-")
}
EOF

$ cat > app.ts <<'EOF'
import slug from "./slug"

console.log(slug("Hello World"))
EOF
```

With no declaration, importing it is the familiar `TS7016`:

```console
$ tsc --noEmit app.ts
app.ts(1,18): error TS7016: Could not find a declaration file for module './slug'. '/home/learner/lab/typing-an-untyped-library/local-dts/slug.js' implicitly has an 'any' type.
```

The module's *base name* is `slug`, so its declaration file is `slug.d.ts`, beside it. Because `module.exports` is a bare function, the declaration is a single `declare function` plus `export =` to say "the whole module *is* this function":

```console runnable
$ cat > slug.d.ts <<'EOF'
declare function slug(input: string): string

export = slug
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

`declare function` gives a signature with no body — a promise about a function that already exists in the `.js`. `export =` exports that function as the module's entire value, mirroring `module.exports = function ...`. The compile is clean, and the program runs:

```console runnable
$ tsx app.ts
hello-world
```

Nothing in `slug.d.ts` runs; it vanishes at build time. All it did was teach the compiler that `slug` takes a `string` and returns a `string`, so `slug("Hello World")` type-checks and a call like `slug(42)` would not.

```quiz
id: wld-no-bodies
question: "What belongs in a `.d.ts` file?"
options:
  - text: "Only type information — `declare` statements, interfaces, and signatures with no function bodies; it emits nothing"
    correct: true
  - "The full implementation, same as a `.ts` file, but with stricter types"
  - "A copy of the library's JavaScript with type annotations added inline"
  - "Only `import` and `export` statements that re-export the library"
explain: "A declaration file describes shapes and contains no runnable code. The implementation already lives in the library's `.js`. The `.d.ts` is read for types and then erased, so a function in it is a signature with no body."
```

## Typing a dependency you import by name

Colocating a `.d.ts` works when you can put a file next to the code. But for a package you import by its bare name — `import x from "widgets"` — there is no local file to sit beside. The tool there is an **ambient module declaration**: a `declare module "widgets"` block, which can live in any `.d.ts` the project includes.

First see what a bare untyped import looks like. Note the error is *different* from `TS7016`:

```console runnable
$ cat > use.ts <<'EOF'
import shouter from "shouter"

console.log(shouter.shout("hi"))
EOF

$ tsc --noEmit use.ts
use.ts(1,21): error TS2307: Cannot find module 'shouter' or its corresponding type declarations.
```

`TS2307` — *cannot find the module at all*. With a relative local file the compiler at least resolved the `.js` and complained only about missing types (`TS7016`); here the bare specifier `"shouter"` resolves to nothing, so it is a harder "not found." An ambient declaration tells the compiler the module exists and what shape it has:

```console runnable
$ cat > shouter.d.ts <<'EOF'
declare module "shouter" {
  const shouter: {
    shout(input: string): string
  }
  export = shouter
}
EOF

$ tsc --noEmit use.ts shouter.d.ts

$ echo "exit $?"
exit 0
```

The `declare module "shouter"` block names the exact specifier you import and describes its exports. With it in the program, `import shouter from "shouter"` type-checks and `shouter.shout` is known to return a `string`.

One lab detail worth naming: we passed `shouter.d.ts` on the command line (`tsc use.ts shouter.d.ts`). A single-file `tsc use.ts` invocation compiles only the files it is given and the modules they resolve — it does *not* scan the folder for ambient declarations, so it would still report `TS2307`. In a real project you never list the file by hand: your `tsconfig.json`'s `include` glob pulls in every `.d.ts`, so a `declare module` block anywhere in the project is always in scope. Configuring that is the subject of [[ambient-and-global-types]].

```quiz
id: wld-2307-vs-7016
question: "You import a bare package name and get `TS2307: Cannot find module`, not `TS7016`. What is the difference?"
options:
  - text: "`TS2307` means the module did not resolve to any file at all; `TS7016` means its code resolved but has no declaration"
    correct: true
  - "They are the same error with two codes; the code is random"
  - "`TS2307` is for relative imports and `TS7016` is for bare imports"
  - "`TS2307` means the types are wrong; `TS7016` means they are missing"
explain: "`TS7016` is raised when the compiler found the module's `.js` but no `.d.ts` beside it. `TS2307` is raised earlier, when the specifier resolves to nothing at all — common for a bare package name with no `node_modules` entry and no ambient declaration in scope."
```

## Growing the declaration

Real modules export more than one thing, and the declaration grows with them. Inside a `declare module` block (or at the top level of a colocated `.d.ts`) you use the same type tools you already know: `interface` for object shapes, `export function` for named exports, overloads by writing a signature twice. A fuller declaration for a hypothetical `widgets` package:

```text
declare module "widgets" {
  export interface Widget {
    id: string
    label: string
    disabled?: boolean
  }

  export function create(label: string): Widget
  export function render(w: Widget): string
}
```

This is the same shape as any module's public API, written as signatures. Favor `interface` for object types a consumer might want to extend, give optional members a `?`, and type callbacks fully. You are describing a contract other code will lean on, so the care you spend here is the care every caller gets back as checking. The deeper patterns — overloads, generics in declarations, merging — are what [[declaration-files]] covers in full; this lesson is the minimum to unstick an untyped import today.

```mistakes
- **Putting a function body in a `.d.ts`.** `declare function f(x: number): number { return x }` is an error — declarations have no bodies. Write the signature and stop at the `)`.
- **Naming the colocated file wrong.** The declaration for `slug.js` must be `slug.d.ts`, same base name, same folder. `types.d.ts` beside `slug.js` does *not* become its declaration.
- **Using a relative path in `declare module`.** `declare module "shouter"` matches the bare specifier `"shouter"`. For a local file you colocate a `.d.ts` instead; a `declare module \"./slug\"` block is a different, rarer tool and not the default move.
- **Expecting a lone `tsc file.ts` to find your ambient declaration.** Single-file compiles only see the files passed and what they import. Rely on a `tsconfig.json` `include` in real projects so every `.d.ts` is in scope.
```

## Practice

```task
id: wld-colocated
title: Hand-write a colocated declaration
goal: |
  Work in `~/lab/typing-an-untyped-library/local-dts`. Create `clamp.js` exporting `module.exports = function (n, lo, hi) { return Math.max(lo, Math.min(hi, n)) }`. Then `run.ts` that does `import clamp from "./clamp"` and prints `clamp(12, 0, 10)`. Write a colocated `clamp.d.ts` declaring the function so it type-checks, and run it.

  The output must be:

  ```
  10
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/local-dts
hints:
  - 'The declaration file is `clamp.d.ts`, beside `clamp.js`.'
  - 'Use `declare function clamp(n: number, lo: number, hi: number): number` then `export = clamp`.'
  - 'Run with `tsx run.ts`.'
checks:
  - name: The typed call runs
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && tsx run.ts
    expect: '10'
  - name: It type-checks with the declaration
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && tsc --noEmit run.ts && echo clean
    expect: clean
  - name: The declaration has no function body
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && grep -q 'declare function clamp' clamp.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-an-untyped-library/local-dts
  cat > clamp.js <<'EOF'
  module.exports = function (n, lo, hi) {
    return Math.max(lo, Math.min(hi, n))
  }
  EOF
  cat > run.ts <<'EOF'
  import clamp from "./clamp"

  console.log(clamp(12, 0, 10))
  EOF
  cat > clamp.d.ts <<'EOF'
  declare function clamp(n: number, lo: number, hi: number): number

  export = clamp
  EOF
  tsc --noEmit run.ts
  tsx run.ts
```

```task
id: wld-ambient-module
title: Type a bare dependency with declare module
goal: |
  Still in `~/lab/typing-an-untyped-library/local-dts`, write `client.ts` that does `import api from "fake-api"` and calls `api.ping()`. You have no `fake-api` package. Write an ambient declaration file `fake-api.d.ts` with a `declare module "fake-api"` block exporting an object whose `ping()` returns a `string`. Confirm `tsc --noEmit client.ts fake-api.d.ts` type-checks (exit 0), and that compiling `client.ts` alone reports `TS2307`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/local-dts
hints:
  - 'The block is `declare module "fake-api" { const api: { ping(): string }; export = api }`.'
  - 'Pass both files to type-check: `tsc --noEmit client.ts fake-api.d.ts`.'
  - 'Compiling `client.ts` on its own does not see the ambient file, so it is `TS2307`.'
checks:
  - name: With the ambient declaration it type-checks
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && tsc --noEmit client.ts fake-api.d.ts && echo clean
    expect: clean
  - name: Without it the bare import is TS2307
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && tsc --noEmit client.ts 2>&1 | grep -q "TS2307" && echo caught
    expect: caught
  - name: The declaration uses a declare module block
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && grep -q 'declare module "fake-api"' fake-api.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-an-untyped-library/local-dts
  cat > client.ts <<'EOF'
  import api from "fake-api"

  console.log(api.ping())
  EOF
  cat > fake-api.d.ts <<'EOF'
  declare module "fake-api" {
    const api: {
      ping(): string
    }
    export = api
  }
  EOF
  tsc --noEmit client.ts fake-api.d.ts && echo clean
  tsc --noEmit client.ts
```
