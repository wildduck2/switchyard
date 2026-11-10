---
id: emitting-declarations
title: "Emitting declarations"
summary: "When you publish a TypeScript library, consumers need its types, and the compiler generates them for you: `--declaration` emits a `.d.ts` beside every `.js`, so a package ships its runtime and its API in one build. This lesson builds a small library to an output folder with `--declaration --outDir`, reads the paired `.js` and `.d.ts` it produces, points a `package.json` `types` field at the declaration, and splits the types into their own folder with `--declarationDir`."
minutes: 26
objectives:
  - "Emit a `.d.ts` beside each `.js` with `--declaration`"
  - "Send the build to a folder with `--outDir`"
  - "Read the paired runtime and declaration a build produces"
  - "Point a package's `types` field at its emitted declaration"
  - "Separate declarations into their own folder with `--declarationDir`"
sources:
  - title: "TSConfig: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
  - title: "TSConfig: declarationDir"
    url: https://www.typescriptlang.org/tsconfig/#declarationDir
  - title: "TSConfig: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
resources:
  - title: "TypeScript Handbook: Publishing declaration files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
    kind: docs
    note: "The end-to-end story of shipping types with a package — where the `.d.ts` goes, how `types` and `exports` point at it, and the bundled-vs-DefinitelyTyped choice. The practical sequel to this lesson."
  - title: "TSConfig: outDir"
    url: https://www.typescriptlang.org/tsconfig/#outDir
    kind: reference
    note: "The flag that sends compiled output to a build folder instead of beside the source. Paired with `declaration`, it is how a library keeps its `src` clean and its `dist` shippable."
---

## Types are part of what you ship

A published TypeScript library is JavaScript — that is what runs. But a *typed* library ships its `.d.ts` files too, so that when someone installs it, their compiler knows the API without ever seeing your source. You do not write those declaration files by hand. The compiler generates them from the same source it compiles, with one flag: `--declaration`.

Build a small library and send the output to a `dist` folder:

```console runnable
$ mkdir -p ~/lab/declaration-files/emit

$ cd ~/lab/declaration-files/emit

$ cat > geometry.ts <<'EOF'
export interface Rect {
  width: number
  height: number
}

export function area(r: Rect): number {
  return r.width * r.height
}

export function perimeter(r: Rect): number {
  return 2 * (r.width + r.height)
}
EOF

$ tsc --declaration --outDir dist geometry.ts

$ ls dist
geometry.d.ts
geometry.js
```

Two files came out of one. `--outDir dist` put the build in its own folder instead of beside the source, and `--declaration` made the compiler emit a `geometry.d.ts` next to the `geometry.js`. A real build adds `--outDir` so `src` stays clean and `dist` holds everything to publish.

## The two halves of the build

Read what landed in `dist`. The `.js` is the runtime — the three declarations compiled to plain JavaScript, types erased:

```console runnable
$ cat dist/geometry.js
export function area(r) {
    return r.width * r.height;
}
export function perimeter(r) {
    return 2 * (r.width + r.height);
}
```

The `interface Rect` is gone from the `.js` — an interface has no runtime, so it compiles to nothing. The `.d.ts` is where it survives, alongside the signatures of the two functions:

```console runnable
$ cat dist/geometry.d.ts
export interface Rect {
    width: number;
    height: number;
}
export declare function area(r: Rect): number;
export declare function perimeter(r: Rect): number;
```

This is the file a consumer's compiler reads. It has the full public API — the `Rect` shape, both function signatures — and none of the bodies. Ship `dist/geometry.js` and `dist/geometry.d.ts` together and someone who installs your package gets working code *and* full type-checking, with autocomplete on `area`, `perimeter` and every field of `Rect`.

## Pointing consumers at the types

Emitting the `.d.ts` is half the job; the package also has to tell the compiler where it is. That is the `types` field in `package.json` (sometimes written `typings`), right next to `main`:

```console
{
  "name": "geometry",
  "version": "1.0.0",
  "main": "dist/geometry.js",
  "types": "dist/geometry.d.ts"
}
```

`main` points at the runtime entry, `types` at the declaration entry. When someone writes `import { area } from "geometry"`, their compiler reads `main` to find the code and `types` to find the API. A package with `main` but no `types` is the untyped package from the last lesson — the one that makes a consumer write an ambient `declare module` or reach for `@types`. Emitting declarations and pointing `types` at them is what makes a package typed out of the box.

```quiz
id: emit-types-field
question: "A package ships `dist/index.js` and `dist/index.d.ts`. What makes a consumer's compiler use the declaration automatically?"
options:
  - text: "A `types` (or `typings`) field in `package.json` pointing at `dist/index.d.ts`"
    correct: true
  - "Nothing — the compiler always finds a `.d.ts` by guessing"
  - "The consumer must copy the `.d.ts` into their own project"
  - "The `.d.ts` only works if it sits in the project root"
explain: "The `types` field tells the compiler where the package's declarations are, the way `main` tells it where the runtime entry is. Without it, the compiler cannot find the bundled `.d.ts` and treats the package as untyped."
```

## Types in their own folder

Sometimes you want the declarations separate from the JavaScript — a `types` tree beside a `dist` tree, say. `--declarationDir` sends every `.d.ts` to its own folder, and pairing it with `--emitDeclarationOnly` emits just the types:

```console runnable
$ tsc --declaration --emitDeclarationOnly --declarationDir types geometry.ts

$ ls types
geometry.d.ts
```

Only `types/geometry.d.ts` came out — no `.js`, because `--emitDeclarationOnly` skipped the runtime, and the declaration went to `types/` because `--declarationDir` redirected it. This is the layout you use when a bundler builds your JavaScript and you only want the compiler for the types: let the bundler write `dist`, let `tsc` write `types`, and point `package.json` at each.

```quiz
id: emit-declarationdir
question: "What does `tsc --declaration --emitDeclarationOnly --declarationDir types geometry.ts` produce?"
options:
  - text: "Only `types/geometry.d.ts` — declarations, in the `types` folder, with no JavaScript"
    correct: true
  - "Both `geometry.js` and `geometry.d.ts` in the `types` folder"
  - "A single `types.d.ts` combining every input"
  - "Nothing, because the flags conflict"
explain: "`--emitDeclarationOnly` suppresses the `.js`, `--declaration` turns on `.d.ts` emission, and `--declarationDir` sends it to `types/`. The result is the declaration alone, in its own folder."
```

```mistakes
- **Publishing the `.js` without the `.d.ts`.** The code runs, but every consumer gets `any` and has to write their own declarations. Emit and ship the types too.
- **Emitting declarations but forgetting the `types` field.** The `.d.ts` is in the package, but the compiler never looks for it. `main` points at runtime; `types` must point at the declaration.
- **Committing `dist` to source control.** The build is generated. Emit it at publish time; keep `src` as the source of truth.
- **Expecting `--declaration` alone to skip the JavaScript.** It emits the `.d.ts` *and* the `.js`. Add `--emitDeclarationOnly` when you want the types only.
```

## Practice

```task
id: emit-paired-build
title: Build a library with paired declarations
goal: |
  Work in `~/lab/declaration-files/emit-task`. A `temp.ts` library is already there, exporting `toF` and `toC`. Compile it with declarations into a `build` folder so both `build/temp.js` and `build/temp.d.ts` are produced.

  A check that both halves landed should print:

  ```
  both
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/emit-task
  cat > /home/learner/lab/declaration-files/emit-task/temp.ts <<'EOF'
  export function toF(c: number): number {
    return (c * 9) / 5 + 32
  }

  export function toC(f: number): number {
    return ((f - 32) * 5) / 9
  }
  EOF
hints:
  - 'Turn on declarations with `--declaration` and set the folder with `--outDir build`.'
  - 'The whole command is `tsc --declaration --outDir build temp.ts`.'
  - 'Afterwards `build/` holds both `temp.js` and `temp.d.ts`.'
checks:
  - name: Both the JS and the declaration are emitted to build
    run: cd /home/learner/lab/declaration-files/emit-task && tsc --declaration --outDir build temp.ts && test -f build/temp.js && test -f build/temp.d.ts && echo both
    expect: both
  - name: The declaration carries the toF signature with no body
    run: 'cd /home/learner/lab/declaration-files/emit-task && grep -q ''export declare function toF(c: number): number;'' build/temp.d.ts && test "$(grep -c ''return'' build/temp.d.ts)" = "0" && echo ok'
    expect: ok
solution: |
  cd ~/lab/declaration-files/emit-task
  tsc --declaration --outDir build temp.ts
  ls build
  cat build/temp.d.ts
```

```task
id: emit-types-only
title: Emit declarations into their own folder
goal: |
  Still working from `~/lab/declaration-files/types-task`, a `color.ts` library is present. Emit only its declarations into a `dts` folder — no JavaScript — using `--emitDeclarationOnly` and `--declarationDir`.

  A check that the types landed alone should print:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-files/types-task
  cat > /home/learner/lab/declaration-files/types-task/color.ts <<'EOF'
  export interface Rgb {
    r: number
    g: number
    b: number
  }

  export function hex(c: Rgb): string {
    const h = (n: number) => n.toString(16).padStart(2, "0")
    return "#" + h(c.r) + h(c.g) + h(c.b)
  }
  EOF
hints:
  - 'Combine three flags: `--declaration --emitDeclarationOnly --declarationDir dts`.'
  - 'The `.d.ts` goes to `dts/`; no `.js` is emitted at all.'
  - 'Confirm with `test -f dts/color.d.ts` and `test ! -f dts/color.js`.'
checks:
  - name: The declaration is emitted to dts with no JavaScript
    run: cd /home/learner/lab/declaration-files/types-task && tsc --declaration --emitDeclarationOnly --declarationDir dts color.ts && test -f dts/color.d.ts && test ! -f dts/color.js && echo ok
    expect: ok
  - name: The Rgb interface is in the declaration
    run: cd /home/learner/lab/declaration-files/types-task && grep -q 'interface Rgb' dts/color.d.ts && echo found
    expect: found
solution: |
  cd ~/lab/declaration-files/types-task
  tsc --declaration --emitDeclarationOnly --declarationDir dts color.ts
  ls dts
  cat dts/color.d.ts
```
