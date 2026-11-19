---
id: writing-a-local-dts
title: "Writing a local .d.ts"
summary: "When no `@types` package exists, you write the declaration yourself. A `.d.ts` file holds only types, such as `declare` statements, interfaces and function signatures with no bodies, and it is erased at build time. This lesson writes two kinds by hand. The first sits beside a local module and shares its base name. The second is a `declare module \"name\"` block that types a dependency you import by package name, so the compiler accepts an import that it could not resolve before."
minutes: 27
objectives:
  - "Write a `.d.ts` that holds only `declare` statements and signatures, with no implementations"
  - "Match a declaration file to the module beside it by base name"
  - "Type a dependency imported by package name with a `declare module \"name\"` block"
  - "Tell `TS7016`, where the code was found without types, from `TS2307`, where nothing was found"
  - "Know that a project's `tsconfig.json` brings every `.d.ts` file into the program"
sources:
  - title: "TypeScript Handbook: Introduction to Declaration Files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
  - title: "TypeScript Handbook: Declaration Reference"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html
  - title: "TypeScript Handbook: Modules .d.ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/templates/module-d-ts.html
resources:
  - title: "TypeScript Modules Reference: Ambient Modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#ambient-modules
    kind: reference
    note: "The rules for `declare module \"name\"`, including how the same block in a file with an import or export becomes a module augmentation instead."
  - title: "TypeScript Handbook: Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
    kind: docs
    note: "The conventions for hand-written declarations, such as how to type callbacks and overloads, and the mistakes that make a `.d.ts` harder to use than the library it describes."
---

## A declaration file is types with the code removed

A `.d.ts` file contains only type information, such as `declare` statements, interfaces, type aliases and function or class signatures with no bodies. It never emits anything. The compiler reads it to learn shapes and then drops it. That suits a library whose implementation already exists in JavaScript, because you only describe the code and do not rewrite it.

Start from the error for an untyped dependency. This local module exports a function instead of an object, which is the common shape for a small utility:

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

With no declaration, the import gives the familiar `TS7016`, at the opening quote of `"./slug"`:

```console runnable
$ tsc --noEmit app.ts
app.ts(1,18): error TS7016: Could not find a declaration file for module './slug'. '/home/learner/lab/typing-an-untyped-library/local-dts/slug.js' implicitly has an 'any' type.
```

The base name of the module is `slug`, so its declaration file is `slug.d.ts`, in the same folder. `module.exports` is a single function, so the declaration is one `declare function` and an `export =` that makes that function the whole module:

```console runnable
$ cat > slug.d.ts <<'EOF'
declare function slug(input: string): string

export = slug
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

`declare function` gives a signature with no body, which is a promise about a function that already exists in the `.js`. `export =` makes that function the entire value of the module, the same way `module.exports = function ...` does. The compile is clean, and the program runs:

```console runnable
$ tsx app.ts
hello-world
```

Nothing in `slug.d.ts` runs, and it disappears at build time. It only told the compiler that `slug` takes a `string` and returns a `string`. So `slug("Hello World")` type-checks, and a call with a number does not:

```console runnable
$ cat > bad.ts <<'EOF'
import slug from "./slug"
slug(42)
EOF

$ tsc --noEmit bad.ts
bad.ts(2,6): error TS2345: Argument of type 'number' is not assignable to parameter of type 'string'.
```

The position `(2,6)` points at `42` on line 2. Without the declaration, `slug` was `any`, and this call would have compiled.

```quiz
id: wld-no-bodies
question: "What belongs in a `.d.ts` file?"
options:
  - text: "Only type information, because a `.d.ts` holds `declare` statements, interfaces and signatures with no bodies, and emits nothing"
    correct: true
  - "The full implementation, because a `.d.ts` is a `.ts` file with stricter types"
  - "A copy of the library's JavaScript, because the types are added inline to the code"
  - "Only `import` and `export` statements, because a `.d.ts` re-exports the library"
explain: "A declaration file describes shapes and contains no runnable code. The implementation already lives in the `.js` of the library. The `.d.ts` is read for types and then erased, so a function in it is a signature with no body."
```

## Typing a dependency you import by name

A `.d.ts` beside the file works when you can put a file next to the code. A package that you import by name, as in `import x from "widgets"`, has no local file to sit beside. The tool for that is an *ambient module declaration*, a `declare module "widgets"` block that can live in any `.d.ts` in the program.

First, see what an import of a package that does not exist looks like. The error is different from `TS7016`:

```console runnable
$ cat > use.ts <<'EOF'
import shouter from "shouter"

console.log(shouter.shout("hi"))
EOF

$ tsc --noEmit use.ts
use.ts(1,21): error TS2307: Cannot find module 'shouter' or its corresponding type declarations.
```

`TS2307` means that the compiler could not find the module at all. For the relative import, the compiler found `slug.js` and complained only about the missing types with `TS7016`. Here, `"shouter"` resolves to nothing, since no `node_modules/shouter` exists. An ambient declaration tells the compiler that the module exists and what shape it has:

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

The `declare module "shouter"` block names the exact specifier that you import and describes its exports. With it in the program, `import shouter from "shouter"` type-checks, and the compiler knows that `shouter.shout` returns a `string`.

The command passed `shouter.d.ts` to `tsc` along with `use.ts`. When you name files on the command line, `tsc` compiles only those files and the modules that they import. It does not search the folder for ambient declarations, so `tsc --noEmit use.ts` alone still reports `TS2307`. In a real project you never list the file by hand. A `tsconfig.json` with no `files` or `include` takes every `.ts` and `.d.ts` file under its folder, so a `declare module` block anywhere in the project is in scope. [[ambient-and-global-types]] covers how declaration files reach the program in more detail.

```quiz
id: wld-2307-vs-7016
question: "You import a bare package name and get `TS2307: Cannot find module`, not `TS7016`. What is the difference?"
options:
  - text: "`TS2307` means that the module resolved to no file at all, and `TS7016` means that its code resolved without a declaration"
    correct: true
  - "They are the same error, because the compiler picks one of the two codes at random"
  - "`TS2307` is for relative imports, because `TS7016` applies only to package names"
  - "`TS2307` means that the types are wrong, because `TS7016` is the code for missing types"
explain: "`TS7016` is raised when the compiler found the `.js` of the module but no `.d.ts` for it. `TS2307` is raised when the specifier resolves to nothing at all. That is common for a package name with no `node_modules` entry and no ambient declaration in scope."
```

## Growing the declaration

Real modules export more than one thing, and the declaration grows with them. Inside a `declare module` block, or at the top level of a `.d.ts` beside the file, you use the type tools you already know. An `interface` describes an object shape, `export function` declares a named export, and two signatures for the same function make an overload. A fuller declaration for an imaginary `widgets` package looks like this:

```ts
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

This is the public API of a module, written as signatures. Prefer `interface` for object types that a user might want to extend, mark optional members with `?`, and give callbacks full parameter and return types. Other code relies on this contract, and every caller is checked against it. This lesson is the minimum that gets an untyped import to compile. The typing-a-commonjs-module lesson of this module covers `export =` in full.

```mistakes
- **Putting a function body in a `.d.ts`.** `declare function f(x: number): number { return x }` fails with `TS1183: An implementation cannot be declared in ambient contexts`. Write the signature and end it after the return type.
- **Giving the declaration file the wrong name.** The declaration for `slug.js` must be `slug.d.ts`, with the same base name in the same folder. A `types.d.ts` beside `slug.js` does not become its declaration.
- **Using a relative path in `declare module`.** `declare module "./slug"` fails with `TS2436: Ambient module declaration cannot specify relative module name`. An ambient module declaration works only for a package name. For a local file, put a `.d.ts` beside it instead.
- **Expecting `tsc file.ts` to find your ambient declaration.** With file names on the command line, `tsc` sees only those files and what they import. In a real project, a `tsconfig.json` brings every `.d.ts` into scope.
```

## Practice

```task
id: wld-colocated
title: Hand-write a colocated declaration
goal: |
  Work in `~/lab/typing-an-untyped-library/local-dts`. Write three files:

  - `clamp.js`, plain JavaScript that sets `module.exports` to a function of `n`, `lo` and `hi`, which returns `Math.max(lo, Math.min(hi, n))`.
  - `run.ts`, which imports it with `import clamp from "./clamp"` and prints `clamp(12, 0, 10)`.
  - `clamp.d.ts` beside `clamp.js`, which declares the function with `declare function` so that `run.ts` type-checks.

  One check runs `tsc --noEmit run.ts`, which must report no errors, and another looks for `declare function clamp` in `clamp.d.ts`. The output of `tsx run.ts` must be exactly:

  ```
  10
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/local-dts
hints:
  - 'The declaration file is `clamp.d.ts`, beside `clamp.js`.'
  - 'Use `declare function clamp(n: number, lo: number, hi: number): number` and then `export = clamp`.'
  - 'Run with `tsx run.ts`.'
checks:
  - name: The typed call runs
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && tsx run.ts
    expect: '10'
  - name: It type-checks with the declaration
    run: cd /home/learner/lab/typing-an-untyped-library/local-dts && tsc --noEmit run.ts && echo clean
    expect: clean
  - name: The declaration uses declare function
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
  Work in `~/lab/typing-an-untyped-library/local-dts`. There is no `fake-api` package. Write two files:

  - `client.ts`, which imports `api` with `import api from "fake-api"` and prints `api.ping()`.
  - `fake-api.d.ts`, with a `declare module "fake-api"` block that exports an object whose `ping()` method returns a `string`.

  One check runs `tsc --noEmit client.ts fake-api.d.ts`, which must report no errors. A second check runs `tsc --noEmit client.ts` alone and looks for `TS2307`, because the compiler does not see the ambient file. A third looks for `declare module "fake-api"` in `fake-api.d.ts`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/local-dts
hints:
  - 'The block is `declare module "fake-api" { const api: { ping(): string }; export = api }`.'
  - 'Pass both files to `tsc`, as in `tsc --noEmit client.ts fake-api.d.ts`.'
  - '`tsc --noEmit client.ts` on its own does not see the ambient file, so it reports `TS2307`.'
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
