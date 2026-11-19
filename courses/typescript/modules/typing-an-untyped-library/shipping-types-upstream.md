---
id: shipping-types-upstream
title: "Shipping types upstream"
summary: "A local `.d.ts` fixes the problem for you, and shipping types upstream fixes it for everyone. For a package that you write, you generate the declarations from your TypeScript source with `--declaration` and point the `types` field of `package.json` at the result, so users get the types with no `@types` install. For a package that you do not own, you add a declaration to DefinitelyTyped, which publishes it as `@types/<name>`. This lesson emits a real `.d.ts` from source, builds a package whose types load through its `types` field, and walks through a DefinitelyTyped contribution."
minutes: 26
objectives:
  - "Generate a `.d.ts` from TypeScript source with `--declaration --emitDeclarationOnly`"
  - "Point the `types` field of a package at its bundled declaration file"
  - "Confirm that an importing file finds bundled types with no `@types` package"
  - "Describe how to contribute types to DefinitelyTyped for a package that you do not own"
  - "Choose between bundling types and contributing to DefinitelyTyped"
sources:
  - title: "TypeScript Handbook: Publishing"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
  - title: "GitHub: DefinitelyTyped"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
resources:
  - title: "TSConfig Reference: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
    kind: reference
    note: "Emits the `.d.ts` files without the `.js`, which is what you want when a bundler builds your JavaScript and you need the compiler only for types."
  - title: "npm Docs: package.json"
    url: https://docs.npmjs.com/cli/configuring-npm/package-json/
    kind: docs
    note: "The fields that matter for shipping types, such as `types`, `main` and `exports`, and how a published package says where its declarations live."
---

## Two ways to give users types

There are two lasting fixes for an untyped dependency, and both are better than a local `.d.ts` that helps only you:

- Bundle the types in the package when you write it or can send a pull request. The package ships its own `.d.ts` and says where it is, so every user gets types with no extra install.
- Contribute to DefinitelyTyped when the package belongs to someone else and bundling is not an option. You add a declaration to the DefinitelyTyped repository, and it is published as `@types/<name>` for everyone.

The first is the modern default and the one to prefer. The second is how the large back catalog of untyped npm packages got its types.

## Generating the declaration from source

If your package is written in TypeScript, you do not write its `.d.ts` by hand, because the compiler generates it. `--declaration` turns on declaration emit, and `--emitDeclarationOnly` writes only the `.d.ts` and leaves the `.js` to your bundler or a separate build:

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

The generated `shape.d.ts` is the public signature with the body removed. `tsc` adds `declare` and a closing semicolon, and the parameter and return types come from the source. The file always matches the source, because the compiler writes it from the source on every build. That is the advantage of writing a package in TypeScript. The types come at no extra cost and never drift from the code, unlike a hand-written declaration that you must remember to update.

```quiz
id: stu-emit
question: "You author a library in TypeScript and want to ship its declarations. What produces them?"
options:
  - text: "The compiler with `--declaration`, because it emits a `.d.ts` from your source so that the types cannot drift from the code"
    correct: true
  - "You, by hand, because a `.d.ts` must be written to match the source and kept in sync"
  - "Your users, because you ship the `.ts` files and they compile them"
  - "DefinitelyTyped, because every package's types are published there"
explain: "`--declaration` generates the `.d.ts` from the TypeScript source, so the published types are exactly the public signatures of the source. Writing declarations by hand is for libraries whose implementation is plain JavaScript."
```

## Pointing the package at its types

Generating the `.d.ts` is half the job, and the compiler also has to find it. The `types` field in `package.json` says where the declaration is, and `typings` is an older spelling of the same field. Here is a small package with bundled types, laid out under `node_modules` the way an installed dependency would be:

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

`"types": "index.d.ts"` names the declaration beside the entry point. Now a file imports the package by name, and the compiler finds the bundled types with no `@types` install:

```console runnable
$ cat > consumer.ts <<'EOF'
import { greet } from "greet"

console.log(greet("Ada"))
EOF

$ tsc --noEmit consumer.ts

$ echo "exit $?"
exit 0
```

The import type-checks because the compiler read the `package.json` of `greet`, found the `types` field and loaded `index.d.ts`. It also runs:

```console runnable
$ tsx consumer.ts
Hello, Ada
```

In this package, the field is optional. With no `types` field, the compiler looks for a `.d.ts` beside the file that `main` names, and `index.d.ts` sits beside `index.js`. The field is required when the declaration lives elsewhere, such as `main` pointing at `dist/index.js` with the declaration in `types/index.d.ts`. [[declaration-files]] showed both cases. Setting the field anyway makes the location explicit.

Modern packages often use the `exports` field instead, with a `"types"` condition for each entry point, which lets the types differ between the ESM and CommonJS builds of a package. [[publishing-a-package]] covers that and the steps to publish the package to npm. The principle is the same. A declaration that the compiler can find turns `TS7016` for your users into types that work.

```quiz
id: stu-types-field
question: "Your package sets `\"main\": \"dist/index.js\"` and ships a correct declaration at `types/index.d.ts`, but users still get `TS7016`. What is the most likely cause?"
options:
  - text: "The `package.json` has no `types` field that points at `types/index.d.ts`, so the compiler never finds it"
    correct: true
  - "The declaration has the wrong name, because the compiler accepts only `types.d.ts`"
  - "Users have not installed `@types/<your-package>`, because bundled types also need it"
  - "npm dropped the file, because declaration files cannot be published"
explain: "Without a `types` field or a `types` condition in `exports`, the compiler looks for a `.d.ts` beside the `main` file, here `dist/index.d.ts`. The declaration in `types/` is not beside it, so the compiler never sees it and the import is `TS7016`. A `types` field that points at `types/index.d.ts` fixes it."
```

## Contributing to DefinitelyTyped

When the package is not yours and its author will not bundle types, DefinitelyTyped is the route. It is one GitHub repository, and the types for each package live in a `types/<name>/` folder with a few files, as in this layout for `he`:

```text
types/
  he/
    .npmignore          the files left out of the published package
    he-tests.ts         code that uses the types, which is the test
    index.d.ts          the declarations, written by hand
    package.json        the name, version and owners of @types/he
    tsconfig.json       the compiler settings for this package
```

The `index.d.ts` is the declaration that you would otherwise keep locally. The `he-tests.ts` file never runs. It is TypeScript code that uses the types the way a real program would, and it must type-check, which is how the repository confirms that the declarations are usable and catches regressions. The `version` in `package.json` holds the major and minor version of the library followed by `.9999`, and the publisher sets the patch number. You open a pull request that adds the folder. Once it merges, a bot publishes the folder to npm as `@types/<name>` and publishes again after each later change. That is the package that `npm i -D @types/<name>` from the first lesson of this module installs.

Choose between the two routes this way:

- Bundle the types when you write the package or can get a pull request merged. Types that ship with the code never go stale and need no second package.
- Use DefinitelyTyped when the package is untyped and its author does not maintain types or declines to bundle them. It is the only way to type a dependency that you do not control so that everyone benefits.

```mistakes
- **Shipping the declaration away from `main` with no `types` field.** The file is in the package, but the compiler looks only beside the `main` file and never finds it. Add `"types"` to `package.json`, or put the `.d.ts` beside the `main` file.
- **Writing declarations by hand for a TypeScript package.** They drift from the source the first time someone edits the code. Generate them with `--declaration` so that they always match.
- **Adding types to DefinitelyTyped for a package that already bundles them.** The compiler uses the bundled types and ignores the `@types` package, so the contribution is an outdated copy, and DefinitelyTyped removes such packages. Check whether the library ships its own types first.
- **Leaving out the `<name>-tests.ts` file in a DefinitelyTyped contribution.** Without code that uses the types and type-checks, nothing confirms that the declarations work, and the pull request is not accepted.
```

## Practice

```task
id: stu-emit-dts
title: Generate a declaration from source
goal: |
  Work in `~/lab/typing-an-untyped-library/shipping`. Write `mathlib.ts`, which exports a function `double` that takes a `number` and returns it times 2. Emit only its declaration with `tsc --declaration --emitDeclarationOnly mathlib.ts`.

  One check runs that command and looks for the signature `export declare function double(n: number): number;` in `mathlib.d.ts`. Another confirms that no `mathlib.js` was written.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/shipping
hints:
  - 'Use both flags: `--declaration --emitDeclarationOnly`.'
  - 'The emitted file is `mathlib.d.ts` beside the source.'
  - 'The signature in it is `export declare function double(n: number): number;`.'
checks:
  - name: The declaration is emitted with the signature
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
  Work in `~/lab/typing-an-untyped-library/shipping`. Create a package in `node_modules/tiny` with three files:

  - `package.json`, with `"main": "index.js"` and `"types": "index.d.ts"`.
  - `index.js`, which sets `exports.len` to a function that returns the `length` of its string argument.
  - `index.d.ts`, with `export declare function len(s: string): number`.

  Then write `use-tiny.ts`, which imports `len` from `"tiny"` and prints `len("hello")`. One check runs `tsc --noEmit use-tiny.ts`, which must report no errors, and another looks for a `"types"` field in the package's `package.json`. The output of `tsx use-tiny.ts` must be exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/shipping/node_modules/tiny
hints:
  - 'The `types` field in `package.json` must point at `index.d.ts`.'
  - 'Import by the package name, as in `import { len } from "tiny"`.'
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
