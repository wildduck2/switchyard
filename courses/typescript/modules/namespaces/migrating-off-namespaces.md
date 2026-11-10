---
id: migrating-off-namespaces
title: "Migrating off namespaces"
summary: "Converting a namespace to ES modules is mechanical: delete the `namespace` wrapper, move each `export`ed member to the top level of its own file, drop the namespace prefix from internal references, and replace dotted access with `import`. The payoff is immediate — the result runs under plain `node`, with no `tsx` and no emitted object — because a module has no runtime code to build. This lesson converts the `Geometry` namespace from earlier in the module into two ES-module files, runs them with `node`, and covers the one wrinkle: running a `.ts` file directly means the import keeps its `.ts` extension, which the type-checker accepts only with a flag."
minutes: 26
objectives:
  - "Convert a namespace into a top-level ES module, member by member"
  - "Replace dotted namespace access with `import` between files"
  - "Run the converted modules under plain `node`, without `tsx`"
  - "Explain why a module needs no emitted object, unlike a namespace"
  - "Type-check a `.ts`-extension import with `allowImportingTsExtensions`"
sources:
  - title: "TypeScript Handbook: Namespaces and Modules — Using Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html#using-modules
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "Node.js: TypeScript — Running TypeScript natively"
    url: https://nodejs.org/api/typescript.html#running-typescript-natively
resources:
  - title: "TypeScript Handbook: Namespaces and Modules"
    url: https://www.typescriptlang.org/docs/handbook/namespaces-and-modules.html
    kind: docs
    note: "Reads as the official 'prefer modules' argument, with the pitfalls of namespacing module code. The direct companion to this lesson."
  - title: "TSConfig reference: allowImportingTsExtensions"
    url: https://www.typescriptlang.org/tsconfig/#allowImportingTsExtensions
    kind: reference
    note: "The flag that lets an import specifier end in `.ts`. Needed when you run `.ts` files directly on Node, which requires the extension; the tsconfig-in-depth module covers it alongside the other module settings."
---

## The shape to convert

Recall the `Geometry` namespace from the start of this module — a single file grouping `pi`, `circleArea`, and `squareArea` under one name, run with `tsx` because a namespace emits a runtime object. Here it is again:

```console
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

The conversion to modules is mechanical, and it is the same four steps every time.

## Step one: the member file

Take the namespace body and lift it to the top level of its own file. Each member that was `export`ed inside the namespace becomes a top-level `export`; the `namespace` wrapper disappears, and so does every `Geometry.` prefix, because the members now share a file scope and see each other by their bare names:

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

That is the whole first file. Where the namespace had `export const pi` *inside* a block, the module has `export const pi` at the top level. `circleArea` calls the bare `pi` — inside a module, top-level names are already in scope for each other, so no prefix is needed. The file is now an ES module purely because it contains top-level `export`s.

## Step two: import instead of dotted access

The code that used `Geometry.circleArea(2)` now `import`s exactly what it needs and calls it by name:

```console runnable
$ cat > main.ts <<'EOF'
import { circleArea, squareArea } from "./geometry.ts"

console.log(circleArea(2))
console.log(squareArea(3))
EOF

$ node main.ts
12.56636
9
```

There is the payoff. `node main.ts` — no `tsx`, no compile step. The dotted `Geometry.circleArea` became a named `import` of `circleArea`, and the call lost its prefix. A module has **no runtime object to build**: `export` and `import` are wiring the compiler and the runtime already understand, not a construct that has to be assembled like a namespace's IIFE. So Node's type-stripping, which refused the namespace, runs the module file directly — the exact thing you could not do before the conversion.

```quiz
id: mon-why-node-runs
question: "After converting the `Geometry` namespace to a module, `node main.ts` runs it directly — no `tsx`. Why does that work now when it did not for the namespace?"
options:
  - text: "A module has no runtime object to build, so type-stripping alone can run it; a namespace emits an object, which stripping cannot produce"
    correct: true
  - "`node` gained namespace support in the meantime"
  - "The module is secretly compiled to a namespace first"
  - "`main.ts` has fewer lines, so stripping succeeds"
explain: "`import`/`export` are module wiring, not emitted runtime code the way a namespace's object is. Type-stripping removes the type annotations and the remaining module runs as-is, which is why `node` accepts it."
```

## Step three: the `.ts` extension wrinkle

One detail is worth meeting head-on. Running a `.ts` file directly on Node means the import specifier keeps its extension — `from "./geometry.ts"`, not `"./geometry"` — because Node resolves the real file on disk and does no extension guessing. The type-checker, by default, objects to a `.ts` in an import path:

```console runnable
$ tsc --noEmit main.ts
main.ts(1,40): error TS5097: An import path can only end with a '.ts' extension when 'allowImportingTsExtensions' is enabled.
```

`TS5097` is the compiler saying the `.ts` extension is only allowed when you opt in. Turn the flag on and the type-check passes:

```console runnable
$ tsc --noEmit --allowImportingTsExtensions main.ts

$ echo "exit $?"
exit 0
```

In a real project this flag lives in `tsconfig.json`, set once, and sits alongside the module settings covered by [[tsconfig-in-depth]] and [[module-resolution]]. The short version: Node wants the extension to find the file, and `allowImportingTsExtensions` tells the compiler to accept it. With both in place, the same file type-checks and runs — the end state the migration was for.

```quiz
id: mon-ts5097
question: "Running `.ts` files on Node needs the import to read `from \"./geometry.ts\"`, but `tsc --noEmit main.ts` then reports `TS5097`. What resolves it?"
options:
  - text: "Enable `allowImportingTsExtensions`, which tells the compiler to accept a `.ts` extension in an import path"
    correct: true
  - "Remove the `.ts` extension — Node does not need it"
  - "Rename the files to `.js`"
  - "Switch the import back to a namespace"
explain: "Node requires the real `.ts` extension to resolve the file; the compiler rejects it by default. `allowImportingTsExtensions` opts in, so the import type-checks while staying runnable on Node."
```

```mistakes
- **Leaving the `namespace` wrapper and adding `export` too.** Pick one: a module file has top-level `export`s and no `namespace` block. Keeping both re-creates the construct you were removing.
- **Keeping the dotted prefix inside the module.** After conversion, `circleArea` calls the bare `pi`, not `Geometry.pi`. Top-level module names are in scope for each other.
- **Dropping the `.ts` extension for a Node run.** Node needs `from \"./geometry.ts\"` to find the file. The extension is required there; the compiler accepts it once `allowImportingTsExtensions` is on.
- **Converting every namespace reflexively.** Code you own, yes. But a namespace in a declaration file you only read is not yours to convert — leave third-party typings alone.
```

## Practice

```task
id: mon-split-into-modules
title: Convert a namespace to modules
goal: |
  Work in `~/lab/namespaces/convert`. You are given a namespace to convert. Create two files:

  - `strings.ts`: a module exporting `function shout(s: string): string` (returns `s.toUpperCase() + "!"`) and `function whisper(s: string): string` (returns `s.toLowerCase()`).
  - `main.ts`: imports both from `"./strings.ts"` and prints `shout("hi")` then `whisper("LOUD")`:

  ```
  HI!
  loud
  ```

  Run it with `node main.ts` — no `tsx`, because modules need no emitted object.
setup: |
  mkdir -p /home/learner/lab/namespaces/convert
hints:
  - 'In `strings.ts`, both functions are top-level `export function`, with no `namespace` wrapper.'
  - 'In `main.ts`, write `import { shout, whisper } from "./strings.ts"` — keep the `.ts` extension for Node.'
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
  Still in `~/lab/namespaces/convert`, type-check `main.ts`. First confirm that a plain `tsc --noEmit main.ts` reports `TS5097` (the `.ts` extension is not allowed by default), then confirm that `tsc --noEmit --allowImportingTsExtensions main.ts` is clean and exits 0.
setup: |
  mkdir -p /home/learner/lab/namespaces/convert
hints:
  - 'A plain `tsc --noEmit main.ts` complains about the `.ts` import extension with `TS5097`.'
  - 'Add `--allowImportingTsExtensions` to accept it.'
  - 'The clean run prints nothing; capture `echo "exit $?"`.'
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
