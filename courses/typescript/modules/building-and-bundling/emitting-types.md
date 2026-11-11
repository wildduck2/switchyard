---
id: emitting-types
title: "Emitting types"
summary: "A published package carries not just JavaScript but the `.d.ts` declarations its consumers type-check against, and this lesson is about producing them well. It emits a declaration with a declaration map so an editor can jump from a consumer straight into your source, emits types alone with `emitDeclarationOnly` when a bundler is handling the JavaScript, and turns on `isolatedDeclarations` — the TypeScript 5.5-and-later mode that forces explicit types on every export so declarations can be produced file-by-file without whole-program inference. It closes on why the many `.d.ts` files `tsc` emits are sometimes rolled into one, and which tool does it."
minutes: 25
objectives:
  - "Emit `.d.ts` declarations and a `.d.ts.map` for go-to-definition"
  - "Emit types alone with `emitDeclarationOnly` when a bundler makes the JS"
  - "Require explicit export types with `isolatedDeclarations`"
  - "Read the `isolatedDeclarations` error and fix it with an annotation"
  - "Know why declarations get bundled into one file, and what does it"
sources:
  - title: "TSConfig reference: declarationMap"
    url: https://www.typescriptlang.org/tsconfig/#declarationMap
  - title: "TSConfig reference: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
  - title: "TSConfig reference: isolatedDeclarations"
    url: https://www.typescriptlang.org/tsconfig/#isolatedDeclarations
resources:
  - title: "TypeScript 5.5 release notes: Isolated Declarations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-5.html#isolated-declarations
    kind: reference
    note: "Why isolated declarations exist: with explicit export types, a `.d.ts` can be produced from one file alone, so external tools can emit declarations in parallel and far faster than whole-program inference."
  - title: "API Extractor"
    url: https://api-extractor.com/
    kind: tool
    note: "The Microsoft tool that rolls many emitted `.d.ts` files into a single public declaration file and reports on your package's API surface. One answer to the declaration-bundling problem at the end of this lesson."
---

## Types are part of the build

Compiling a package produces two payloads, and the previous lessons concentrated on the first: the `.js` a runtime executes. The second is the `.d.ts` **declaration** a consumer's compiler reads to type-check their use of your package. [[the-project-layout]] turned declaration emit on with `"declaration": true` and read the result. This lesson goes further — a declaration map for better editor navigation, declarations without JavaScript, and a mode that makes declaration emit fast and local.

## A declaration map for go-to-definition

By default, when a consumer in their editor does "go to definition" on one of your functions, they land in your `.d.ts` — the signature, with no body. A **declaration map** fixes that. `"declarationMap": true` emits a `.d.ts.map` beside each `.d.ts`, linking the declaration back to the original `.ts`. With the map (and your source) shipped, go-to-definition jumps all the way into the real code:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/types/src

$ cd ~/lab/building-and-bundling/types

$ cat > src/index.ts <<'EOF'
export function area(width: number, height: number): number {
  return width * height
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "declaration": true,
    "declarationMap": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc -p .

$ ls dist
index.d.ts
index.d.ts.map
index.js
```

Three files now, where declaration emit alone gave two. Read the declaration and its map:

```console runnable
$ cat dist/index.d.ts
export declare function area(width: number, height: number): number;
//# sourceMappingURL=index.d.ts.map
```

```console runnable
$ cat dist/index.d.ts.map
{"version":3,"file":"index.d.ts","sourceRoot":"","sources":["../src/index.ts"],"names":[],"mappings":"AAAA,wBAAgB,IAAI,CAAC,KAAK,EAAE,MAAM,EAAE,MAAM,EAAE,MAAM,GAAG,MAAM,CAE1D"}
```

The `.d.ts` ends with a `sourceMappingURL` comment pointing at the map, and the map's `sources` field points back at `../src/index.ts`. For this to help a consumer, their installed package has to include the `src` the map refers to — so a package that ships declaration maps also ships its source. A library does this to make itself pleasant to explore; an app that keeps its code private leaves declaration maps off.

```quiz
id: emit-declarationmap
question: "What does `declarationMap: true` give a consumer of your package?"
options:
  - text: "Go-to-definition that lands in your original `.ts` source instead of the `.d.ts` signature — if you also ship the source"
    correct: true
  - "Smaller declaration files"
  - "Runtime source maps for debugging the JavaScript"
  - "Automatic bundling of all declarations into one file"
explain: "A declaration map (`.d.ts.map`) links each declaration back to the source it came from, so an editor's go-to-definition reaches the real code. It only works if the referenced source ships with the package. Runtime debugging is what an ordinary `.js.map` is for — a different map."
```

## Types without JavaScript

When a bundler like esbuild is producing your JavaScript, you do not want `tsc` emitting `.js` too — you only want it for the declarations esbuild cannot make. `emitDeclarationOnly` runs the declaration emit and skips the JavaScript entirely:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/declonly/src

$ cd ~/lab/building-and-bundling/declonly

$ cat > src/index.ts <<'EOF'
export const VERSION: string = "1.0.0"
export function greet(who: string): string {
  return "Hello, " + who
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "declaration": true,
    "emitDeclarationOnly": true,
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc -p .

$ ls dist
index.d.ts
```

Only `index.d.ts` — no `.js`. This is the other half of the bundler pipeline: esbuild builds the runnable code, and `tsc --emitDeclarationOnly` produces the types to ship alongside it. The bundler is fast but makes no declarations; `tsc` makes the declarations. Each tool does the part it is good at.

## isolatedDeclarations: explicit types at the border

Emitting a `.d.ts` normally requires the full type-checker: to write down the type of an export whose type you left implicit, `tsc` has to infer it, and that inference can reach across many files. That is accurate but slow, and it means no other tool can produce your declarations without reimplementing the whole checker.

`isolatedDeclarations` (from TypeScript 5.5, and on by choice in TypeScript 7) changes the deal. It requires every exported declaration to state its types explicitly, so a `.d.ts` can be produced from **one file alone**, with no cross-file inference. The payoff is speed and portability — external build tools can emit declarations in parallel. The cost is that the compiler now rejects an export whose type it would have had to infer:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/isodecl/src

$ cd ~/lab/building-and-bundling/isodecl

$ cat > src/index.ts <<'EOF'
export function makeTag(prefix: string) {
  return prefix.toUpperCase() + "-tag"
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "declaration": true,
    "isolatedDeclarations": true,
    "module": "nodenext",
    "target": "es2022",
    "strict": true
  },
  "include": ["src"]
}
EOF

$ tsc -p .
src/index.ts(2,10): error TS9013: Expression type can't be inferred with --isolatedDeclarations.
```

The function has a parameter type but no **return** type, so the declaration would need the compiler to infer what `makeTag` returns — exactly what `isolatedDeclarations` forbids. The fix is to say it: annotate the return type, and the border of the module is now fully explicit.

```console runnable
$ cat > src/index.ts <<'EOF'
export function makeTag(prefix: string): string {
  return prefix.toUpperCase() + "-tag"
}
EOF

$ tsc -p .

$ cat dist/index.d.ts
export declare function makeTag(prefix: string): string;
```

Clean, and the declaration is exactly the signature you wrote. The discipline `isolatedDeclarations` imposes — explicit types on everything a module exports — is good practice for a public API anyway, which is why it pairs naturally with publishing. [[the-native-compiler-and-migration]] returns to why fast, local declaration emit matters at scale.

```quiz
id: emit-isolated
question: "With `isolatedDeclarations` on, `tsc` rejects an exported function that has typed parameters but no return type. Why?"
options:
  - text: "The declaration would need the compiler to infer the return type, and isolated declarations forbid cross-file inference — so exports must state their types"
    correct: true
  - "The function body has a runtime bug"
  - "Return types are never allowed to be inferred in TypeScript"
  - "`isolatedDeclarations` disables declaration emit entirely"
explain: "Isolated declarations require that a `.d.ts` be producible from one file without inference, so every export must declare its types explicitly. An inferred return type breaks that guarantee, so the compiler asks you to annotate it."
```

## Why declarations get bundled

`tsc` emits one `.d.ts` per source file, mirroring your modules — just as it does for `.js`. For a package with many internal files, that is a sprawl of declaration files, most of them internal detail a consumer should not see. The same instinct that bundles JavaScript applies to types: roll the public declarations into a **single** `.d.ts` that presents one clean API surface.

`tsc` itself does not do this — bundling declarations, like bundling code, is a separate tool's job. The common ones are **API Extractor**, which also reports on your public API, **`rollup-plugin-dts`**, and **tsup**'s `--dts` flag (which wraps exactly this). You emit per-file declarations with `tsc`, then one of these flattens them into the single file your `types` field points at. Authoring those declarations well — what belongs in the public surface, how to model it — is the subject of [[declaration-files]], and shipping them is part of [[publishing-a-package]].

```mistakes
- **Shipping declaration maps without the source.** A `.d.ts.map` points at `src` files. If the package does not include them, go-to-definition lands nowhere. Ship the source, or leave `declarationMap` off.
- **Letting `tsc` emit `.js` when a bundler already does.** Two tools writing the runtime code means duplicated, possibly conflicting output. Use `emitDeclarationOnly` so `tsc` produces only the types.
- **Fighting `isolatedDeclarations` by turning it off.** The errors mark exactly the exports whose types you left implicit. Annotating them is the point — it makes your public API explicit and declaration emit fast.
- **Publishing dozens of internal `.d.ts` files.** Consumers then import types that were never meant to be public. Bundle the declarations into one entry with API Extractor, `rollup-plugin-dts`, or tsup.
```

## Practice

```task
id: emit-decl-and-map
title: Emit a declaration and its map
goal: |
  Work in `~/lab/building-and-bundling/task-types`. Put `export function volume(w: number, h: number, d: number): number` (returns the product) in `src/index.ts`. Write a `tsconfig.json` that turns on both `declaration` and `declarationMap`, with `rootDir` `src` and `outDir` `dist`. Build with `tsc -p .`.

  After the build, `dist` must contain the `.js`, the `.d.ts`, and the `.d.ts.map`. Confirm the map is there:

  ```
  has-map
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-types/src
hints:
  - 'Set both `"declaration": true` and `"declarationMap": true` in `compilerOptions`.'
  - 'Build with `tsc -p .`.'
  - 'Check for `dist/index.d.ts.map` after building.'
checks:
  - name: The declaration is emitted
    run: cd /home/learner/lab/building-and-bundling/task-types && tsc -p . && test -f dist/index.d.ts && echo ok
    expect: ok
  - name: The declaration map is emitted
    run: cd /home/learner/lab/building-and-bundling/task-types && test -f dist/index.d.ts.map && echo has-map
    expect: has-map
  - name: The declaration carries the signature
    run: cd /home/learner/lab/building-and-bundling/task-types && grep -q "function volume" dist/index.d.ts && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/building-and-bundling/task-types/src
  cd ~/lab/building-and-bundling/task-types
  cat > src/index.ts <<'EOF'
  export function volume(w: number, h: number, d: number): number {
    return w * h * d
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "declaration": true,
      "declarationMap": true,
      "module": "nodenext",
      "target": "es2022"
    },
    "include": ["src"]
  }
  EOF
  tsc -p .
  ls dist
```

```task
id: emit-isolated-fix
title: Satisfy isolatedDeclarations
goal: |
  Work in `~/lab/building-and-bundling/task-iso`. Write `src/index.ts` that exports `function label(n: number)` returning `"#" + n` — deliberately without a return type. Write a `tsconfig.json` with `declaration` and `isolatedDeclarations` on, build, and watch it fail. Then add the return type `string` and build clean.

  The final clean build must emit a declaration whose signature includes the return type:

  ```
  iso-clean
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-iso/src
hints:
  - 'With `isolatedDeclarations` on, an export with no return type is an error.'
  - 'Add `: string` as the return type of `label`.'
  - 'After the fix, `dist/index.d.ts` shows `label(n: number): string`.'
checks:
  - name: The annotated build type-checks under isolatedDeclarations
    run: cd /home/learner/lab/building-and-bundling/task-iso && tsc -p . && echo ok
    expect: ok
  - name: The declaration states the return type
    run: 'cd /home/learner/lab/building-and-bundling/task-iso && grep -q "label(n: number): string" dist/index.d.ts && echo iso-clean'
    expect: iso-clean
solution: |
  mkdir -p ~/lab/building-and-bundling/task-iso/src
  cd ~/lab/building-and-bundling/task-iso
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "declaration": true,
      "isolatedDeclarations": true,
      "module": "nodenext",
      "target": "es2022",
      "strict": true
    },
    "include": ["src"]
  }
  EOF
  cat > src/index.ts <<'EOF'
  export function label(n: number): string {
    return "#" + n
  }
  EOF
  tsc -p .
  cat dist/index.d.ts
```
