---
id: migrating-off-namespaces
title: "Migrating off namespaces"
summary: "Converting a namespace to ES modules is mechanical. You delete the `namespace` wrapper, move each exported member to the top level of its own file, drop the namespace prefix inside the file and replace dotted access with `import`. The result runs under plain `node` with no `tsx`, because a module needs no emitted code. This lesson converts the `Geometry` namespace from earlier in the module into two ES module files and runs them with `node`. It also covers the one catch. Running a `.ts` file directly means that the import keeps its `.ts` extension, which the type-checker accepts only with a flag."
minutes: 26
objectives:
  - "Convert a namespace into a top-level ES module, member by member"
  - "Replace dotted namespace access with `import` between files"
  - "Run the converted modules under plain `node`, without `tsx`"
  - "Explain why a module needs no emitted code, unlike a namespace"
  - "Type-check an import that ends in `.ts` with `allowImportingTsExtensions`"
sources:
  - title: "TypeScript Handbook: Namespaces and Modules, Using Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html#using-modules
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "Node.js: Determining Module System"
    url: https://nodejs.org/api/typescript.html#determining-module-system
resources:
  - title: "TypeScript Handbook: Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html
    kind: docs
    note: "The official case for preferring modules, with the pitfalls of putting namespaces inside module code. It is the closest companion to this lesson."
  - title: "TSConfig Reference: allowImportingTsExtensions"
    url: https://www.typescriptlang.org/tsconfig/#allowImportingTsExtensions
    kind: reference
    note: "The flag that lets an import path end in `.ts`. You need it when you run `.ts` files directly on Node, which requires the extension. [[tsconfig-in-depth]] covers it with the other module settings."
---

## The shape to convert

Recall the `Geometry` namespace from the start of this module. It is one file that groups `pi`, `circleArea` and `squareArea` under one name, and it runs with `tsx` because a namespace emits a runtime object. Here it is again, shortened to the three exported members:

```ts
namespace Geometry {
  export const pi = 3.14159
  export function circleArea(r: number): number {
    return pi * r * r
  }
  export function squareArea(side: number): number {
    return side * side
  }
}
console.log(Geometry.circleArea(2))
```

The conversion to modules is mechanical, and it follows the same steps every time.

## Step one: the member file

Take the namespace body and move it to the top level of its own file. Each member that was exported inside the namespace becomes a top-level `export`. The `namespace` wrapper disappears, and so does every `Geometry.` prefix, because the members now share a file scope and see each other by their plain names:

```console runnable
$ mkdir -p ~/lab/namespaces/migrate

$ cd ~/lab/namespaces/migrate

$ cat > geometry.ts <<'EOF'
export const pi = 3.14159

export function circleArea(r: number): number {
  return pi * r * r
}

export function squareArea(side: number): number {
  return side * side
}
EOF
```

That is the whole first file. Where the namespace had `export const pi` inside a block, the module has `export const pi` at the top level. `circleArea` uses the plain `pi`, because top-level names in a module are already in scope for each other. The file is now an ES module only because it contains top-level `export` statements.

## Step two: import instead of dotted access

The code that used `Geometry.circleArea(2)` now imports only what it needs and calls it by name:

```console runnable
$ cat > main.ts <<'EOF'
import { circleArea, squareArea } from "./geometry.ts"

console.log(circleArea(2))
console.log(squareArea(3))
EOF

$ node main.ts
(node:41207) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/namespaces/migrate/main.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
12.56636
9
```

The first four lines are a warning that Node writes to stderr. The `package.json` in `~/lab` has no `type` field, and the `import` line is not valid CommonJS, so Node parses the file again as an ES module and warns that the second parse costs time. A `"type": "module"` field in that `package.json` would remove the warning, and [[typing-node]] covers that field. The last two lines are the program output, `circleArea(2)` and then `squareArea(3)`.

This is the result that the conversion was for. `node main.ts` runs it with no `tsx` and no compile step. The dotted `Geometry.circleArea` became a named import of `circleArea`, and the call lost its prefix. A module needs no emitted code. `export` and `import` are JavaScript syntax that Node runs itself, unlike a namespace, whose object must be built by a function that the compiler writes. So type stripping in Node, which refused the namespace, runs the module file directly, which you could not do before the conversion.

```quiz
id: mon-why-node-runs
question: "After converting the `Geometry` namespace to a module, `node main.ts` runs it directly, no `tsx`. Why does that work now when it did not for the namespace?"
options:
  - text: "A module needs no emitted code, so type stripping alone can run it, while a namespace needs code that stripping cannot produce"
    correct: true
  - "`node` gained namespace support in the meantime, because the conversion turned it on"
  - "The module is compiled to a namespace first, because Node converts modules behind the scenes"
  - "`main.ts` has fewer lines, because stripping fails only on long files"
explain: "`import` and `export` are JavaScript syntax, not code that the compiler must emit, as it must for a namespace object. Type stripping removes the type annotations, and the rest of the module runs as it is, which is why `node` accepts it."
```

## Step three: the `.ts` extension

One detail needs a closer look. Running a `.ts` file directly on Node means that the import path keeps its extension, `from "./geometry.ts"` instead of `"./geometry"`, because Node loads the real file on disk and does not guess extensions. By default, the type-checker rejects a `.ts` in an import path:

```console runnable
$ tsc --noEmit main.ts
main.ts(1,40): error TS5097: An import path can only end with a '.ts' extension when 'allowImportingTsExtensions' is enabled.
```

`TS5097` means that the `.ts` extension is allowed only when you opt in, and `(1,40)` points at the opening quote of `"./geometry.ts"`. Turn the flag on, and the type-check passes:

```console runnable
$ tsc --noEmit --allowImportingTsExtensions main.ts

$ echo "exit $?"
exit 0
```

In a real project, you set this flag once in `tsconfig.json`, next to the module settings that [[tsconfig-in-depth]] and [[module-resolution]] cover. Node wants the extension to find the file, and `allowImportingTsExtensions` tells the compiler to accept it. With both in place, the same file type-checks and runs, which is the end state that the migration was for.

The flag works only when `tsc` writes no `.js`, because the emitted import would still point at a `.ts` file. Without `--noEmit`, the compiler refuses with `TS5096: Option 'allowImportingTsExtensions' can only be used when one of 'noEmit', 'emitDeclarationOnly', or 'rewriteRelativeImportExtensions' is set.` A project that runs its `.ts` files on Node only type-checks with `tsc`, so `noEmit` fits. A project that also builds `.js` files sets `rewriteRelativeImportExtensions`, which rewrites `./geometry.ts` to `./geometry.js` in the output.

```quiz
id: mon-ts5097
question: "Running `.ts` files on Node needs the import to read `from \"./geometry.ts\"`, but `tsc --noEmit main.ts` then reports `TS5097`. What resolves it?"
options:
  - text: "Enable `allowImportingTsExtensions`, because it tells the compiler to accept a `.ts` extension in an import path"
    correct: true
  - "Remove the `.ts` extension, because Node finds the file without it"
  - "Rename the files to `.js`, because the compiler accepts only `.js` paths"
  - "Switch the import back to a namespace, because namespaces need no import paths"
explain: "Node requires the real `.ts` extension to find the file, and the compiler rejects it by default. `allowImportingTsExtensions` opts in, so the import type-checks and still runs on Node."
```

```mistakes
- **Keeping the `namespace` wrapper and exporting it.** `export namespace Geometry { ... }` in a module file still builds a namespace object, and every caller still writes `Geometry.circleArea`. A module file has top-level `export` statements and no `namespace` block, because the file itself is the namespace.
- **Keeping the dotted prefix inside the module.** After the conversion, `circleArea` uses the plain `pi`, not `Geometry.pi`. Top-level names in a module are in scope for each other.
- **Dropping the `.ts` extension for a Node run.** Node needs `from "./geometry.ts"` to find the file. The extension is required there, and the compiler accepts it once `allowImportingTsExtensions` is on.
- **Turning on `allowImportingTsExtensions` in a build that emits.** Without `noEmit`, `emitDeclarationOnly` or `rewriteRelativeImportExtensions`, `tsc` refuses with `TS5096`.
- **Converting every namespace by reflex.** Convert the code that you own. A namespace in a declaration file that you only read is not yours to convert, so leave typings from other packages alone.
```

## Practice

```task
id: mon-split-into-modules
title: Convert a namespace to modules
goal: |
  Work in `~/lab/namespaces/convert`. Write the module form of a `Strings` namespace with two functions, as two files:

  - `strings.ts` is a module that exports `function shout(s: string): string`, which returns `s.toUpperCase() + "!"`, and `function whisper(s: string): string`, which returns `s.toLowerCase()`.
  - `main.ts` imports both from `"./strings.ts"` and prints `shout("hi")` and then `whisper("LOUD")`.

  Run it with `node main.ts` and no `tsx`, because modules need no emitted code.

  One check looks for `export function shout` in `strings.ts` and makes sure that the file has no `namespace`. The output of `node main.ts` must be exactly:

  ```
  HI!
  loud
  ```
setup: |
  mkdir -p /home/learner/lab/namespaces/convert
hints:
  - 'In `strings.ts`, both functions are top-level `export function`, with no `namespace` wrapper.'
  - 'In `main.ts`, write `import { shout, whisper } from "./strings.ts"`, and keep the `.ts` extension for Node.'
  - 'Run `node main.ts`.'
checks:
  - name: The converted modules run under node
    run: cd /home/learner/lab/namespaces/convert && node main.ts
    expect: |
      HI!
      loud
  - name: strings.ts is a module, not a namespace
    run: cd /home/learner/lab/namespaces/convert && grep -q 'export function shout' strings.ts && ! grep -q 'namespace' strings.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/namespaces/convert
  cat > strings.ts <<'EOF'
  export function shout(s: string): string {
    return s.toUpperCase() + "!"
  }
  export function whisper(s: string): string {
    return s.toLowerCase()
  }
  EOF
  cat > main.ts <<'EOF'
  import { shout, whisper } from "./strings.ts"
  console.log(shout("hi"))
  console.log(whisper("LOUD"))
  EOF
  node main.ts
```

```task
id: mon-typecheck-extension
title: Type-check a .ts-extension import
goal: |
  Work in `~/lab/namespaces/convert`, with the `main.ts` and `strings.ts` from the previous task. First confirm that a plain `tsc --noEmit main.ts` reports `TS5097`, because the `.ts` extension is not allowed by default. Then confirm that `tsc --noEmit --allowImportingTsExtensions main.ts` reports no errors.

  One check runs `tsc --noEmit main.ts` and looks for `TS5097` in its output. Another runs `tsc --noEmit --allowImportingTsExtensions main.ts`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/namespaces/convert
hints:
  - 'A plain `tsc --noEmit main.ts` complains about the `.ts` import extension with `TS5097`.'
  - 'Add `--allowImportingTsExtensions` to accept it.'
  - 'The clean run prints nothing, so check its exit status with `echo "exit $?"`.'
checks:
  - name: The default type-check rejects the .ts extension
    run: cd /home/learner/lab/namespaces/convert && tsc --noEmit main.ts 2>&1 | grep -q 'TS5097' && echo rejected
    expect: rejected
  - name: With the flag, the type-check is clean
    run: cd /home/learner/lab/namespaces/convert && tsc --noEmit --allowImportingTsExtensions main.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/namespaces/convert
  tsc --noEmit main.ts 2>&1 | grep -q 'TS5097' && echo rejected
  tsc --noEmit --allowImportingTsExtensions main.ts && echo clean
```
