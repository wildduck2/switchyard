---
id: emitting-types
title: "Emitting types"
summary: "A published package carries the JavaScript and also the `.d.ts` declarations that other projects type-check against, and this lesson is about producing them well. It emits a declaration with a declaration map, so that an editor can jump from code that uses the package into your source. It emits types alone with `emitDeclarationOnly` when a bundler handles the JavaScript. It turns on `isolatedDeclarations`, the mode from TypeScript 5.5 that requires explicit types on exports, so that declarations can be produced one file at a time without inference across the program. It ends on why the many `.d.ts` files that `tsc` emits are sometimes rolled into one, and which tools do it."
minutes: 25
objectives:
  - "Emit `.d.ts` declarations and a `.d.ts.map` for go-to-definition"
  - "Emit types alone with `emitDeclarationOnly` when a bundler makes the JavaScript"
  - "Require explicit export types with `isolatedDeclarations`"
  - "Read the `isolatedDeclarations` error and fix it with an annotation"
  - "Know why declarations get bundled into one file, and what does it"
sources:
  - title: "TSConfig Reference: declarationMap"
    url: https://www.typescriptlang.org/tsconfig/#declarationMap
  - title: "TSConfig Reference: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
  - title: "TSConfig Reference: isolatedDeclarations"
    url: https://www.typescriptlang.org/tsconfig/#isolatedDeclarations
resources:
  - title: "TypeScript 5.5 Release Notes: Isolated Declarations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-5.html#isolated-declarations
    kind: reference
    note: "Why isolated declarations exist. With explicit export types, a `.d.ts` can be produced from one file alone, so other tools can emit declarations in parallel and much faster than inference across the whole program."
  - title: "API Extractor"
    url: https://api-extractor.com/
    kind: tool
    note: "The Microsoft tool that rolls many emitted `.d.ts` files into a single public declaration file and reports on the public API of your package. It is one answer to the problem of bundling declarations at the end of this lesson."
---

## Types are part of the build

Compiling a package produces two kinds of output, and the previous lessons covered the first, the `.js` that a runtime executes. The second is the `.d.ts` declaration file, which the compiler of a project that installs your package reads to type-check its use of your code. [[the-project-layout]] turned on declaration output with `"declaration": true` and read the result. This lesson goes further, with a declaration map for better navigation in an editor, declarations without JavaScript and a mode that makes declaration output fast and local.

## A declaration map for go to definition

By default, when someone runs go to definition in their editor on one of your functions, they land in your `.d.ts`, which holds the signature with no body. A *declaration map* fixes that. `"declarationMap": true` emits a `.d.ts.map` beside each `.d.ts`, which links the declaration back to the original `.ts`. When you ship the map and your source, go to definition jumps into the real code.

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

The commands print nothing until `ls dist`. It lists three files, where `declaration` alone gave two. `index.d.ts` is the declaration, `index.d.ts.map` is its map and `index.js` is the JavaScript. Read the declaration and its map.

```console runnable
$ cat dist/index.d.ts
export declare function area(width: number, height: number): number;
//# sourceMappingURL=index.d.ts.map
```

```console runnable
$ cat dist/index.d.ts.map
{"version":3,"file":"index.d.ts","sourceRoot":"","sources":["../src/index.ts"],"names":[],"mappings":"AAAA,wBAAgB,IAAI,CAAC,KAAK,EAAE,MAAM,EAAE,MAAM,EAAE,MAAM,GAAG,MAAM,CAE1D"}
```

The `.d.ts` holds the signature of `area` with the `declare` keyword, which marks a declaration with no body. It ends with a `sourceMappingURL` comment that points at the map. The map is one line of JSON with these fields:

- `"version":3` is the version of the source map format.
- `"file":"index.d.ts"` names the file that the map belongs to.
- `"sourceRoot":""` is a prefix for the source paths, empty here.
- `"sources":["../src/index.ts"]` points back at the original source, relative to the map.
- `"names":[]` would list renamed identifiers, and there are none.
- `"mappings"` encodes which position in the `.d.ts` came from which position in the source.

For this to help someone, the installed package has to include the `src` that the map refers to, so a package that ships declaration maps also ships its source. A library does this to make itself easy to explore. An app that keeps its code private leaves declaration maps off.

```quiz
id: emit-declarationmap
question: "What does `declarationMap: true` give a project that installs your package?"
options:
  - text: "Go to definition that lands in your original `.ts` source instead of the `.d.ts` signature, because the map links each declaration to its source, if you also ship the source"
    correct: true
  - "Smaller declaration files, because the map replaces part of the `.d.ts`"
  - "Runtime source maps for debugging the JavaScript, because the map covers the `.js`"
  - "One bundled declaration file, because the map merges the `.d.ts` files"
explain: "A declaration map, the `.d.ts.map` file, links each declaration back to the source that it came from, so go to definition in an editor reaches the real code. It works only if the source ships with the package. Runtime debugging uses a different map, the ordinary `.js.map`."
```

## Types without JavaScript

When a bundler like esbuild produces your JavaScript, you do not want `tsc` to emit `.js` too. You want it only for the declarations, which esbuild cannot make. `emitDeclarationOnly` runs the declaration output and skips the JavaScript.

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

The commands print nothing until `ls dist`, which lists only `index.d.ts`, with no `.js`. This is the other half of the bundler pipeline. esbuild builds the code that runs, and `tsc` with `emitDeclarationOnly` produces the types to ship next to it. The bundler is fast but makes no declarations, so `tsc` makes them. Each tool does the part that it is good at.

## isolatedDeclarations, explicit types at the border

Emitting a `.d.ts` normally needs the full type checker. To write down the type of an export whose type you left out, `tsc` has to infer it, and that inference can reach across many files. That is accurate but slow, and it means that no other tool can produce your declarations without rebuilding the whole checker.

`isolatedDeclarations` changes the deal. It arrived in TypeScript 5.5, and it is still off unless you turn it on, in TypeScript 7 too. It requires exported declarations to state their types, so that a `.d.ts` can be produced from one file alone, with no inference. The payoff is speed and portability, because other build tools can emit declarations in parallel. Simple cases still pass, such as `export const VERSION = "1.0.0"`, whose type a tool can read from the literal. The cost is that the compiler now rejects an export whose type it would have to infer.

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

`tsc` reports `TS9013` at line 2, column 10, where the expression `prefix.toUpperCase() + "-tag"` starts. The function has a parameter type but no return type, so the declaration would need the compiler to infer the type of the returned expression. `isolatedDeclarations` forbids that. The fix is to write the type down. Annotate the return type, and the border of the module is fully explicit.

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

The `cat` and `tsc` commands print nothing, because the build is clean now. The declaration is the signature that you wrote. The habit that `isolatedDeclarations` enforces, explicit types on what a module exports, is good practice for a public API anyway, which is why it pairs well with publishing. [[the-native-compiler-and-migration]] covers why fast, local declaration output matters at scale.

```quiz
id: emit-isolated
question: "With `isolatedDeclarations` on, `tsc` rejects an exported function that has typed parameters but no return type. Why?"
options:
  - text: "Exports must state their types, because the declaration would need the compiler to infer the return type, and isolated declarations must be written from one file without inference"
    correct: true
  - "The function body has a runtime bug, because the compiler found one"
  - "TypeScript never infers return types, because every function needs one"
  - "Declaration output is off, because `isolatedDeclarations` disables it"
explain: "Isolated declarations require that a tool can write the `.d.ts` from one file without inference, so exports must declare their types. An inferred return type breaks that guarantee, so the compiler asks you to annotate it."
```

## Why declarations get bundled

`tsc` emits one `.d.ts` for each source file, mirroring your modules, as it does for `.js`. A package with many internal files gets a sprawl of declaration files, and most of them are internal detail that other projects should not see. The reason to bundle JavaScript applies to types too. You roll the public declarations into a single `.d.ts` that presents one clean API.

`tsc` itself does not do this, because bundling declarations, like bundling code, is the job of a separate tool. The common ones are API Extractor, which also reports on your public API, and `rollup-plugin-dts`. tsup builds the same bundle with its `--dts` flag, which uses `rollup-plugin-dts`, and its successor tsdown has a similar option. You emit declarations for each file with `tsc`, and then one of these tools flattens them into the single file that your `types` field points at. [[declaration-files]] covers how to write those declarations well, such as what belongs in the public API and how to model it, and [[publishing-a-package]] covers shipping them.

```mistakes
- **Shipping declaration maps without the source.** A `.d.ts.map` points at `src` files. If the package does not include them, go to definition lands nowhere. Ship the source, or leave `declarationMap` off.
- **Letting `tsc` emit `.js` when a bundler already does.** Two tools that write the runtime code mean duplicated output that can conflict. Use `emitDeclarationOnly`, so that `tsc` produces only the types.
- **Fighting `isolatedDeclarations` by turning it off.** The errors mark the exports whose types you left out. Annotating them is the point, because it makes your public API explicit and declaration output fast.
- **Publishing dozens of internal `.d.ts` files.** Other projects then import types that were never meant to be public. Bundle the declarations into one entry with API Extractor, `rollup-plugin-dts` or tsup.
```

## Practice

```task
id: emit-decl-and-map
title: Emit a declaration and its map
goal: |
  Work in `~/lab/building-and-bundling/task-types`. Put `export function volume(w: number, h: number, d: number): number` in `src/index.ts`, and make it return the product of the three numbers. Write a `tsconfig.json` that turns on both `declaration` and `declarationMap`, with `rootDir` set to `src` and `outDir` set to `dist`. Build with `tsc -p .`.

  One check builds and tests that `dist/index.d.ts` exists, and prints `ok`. Another looks for `function volume` in the declaration and prints `ok`. A third tests that `dist/index.d.ts.map` exists, and must print exactly:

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
  Work in `~/lab/building-and-bundling/task-iso`. Write a `src/index.ts` that exports `function label(n: number)`, which returns `"#" + n`, on purpose without a return type. Write a `tsconfig.json` with `declaration` and `isolatedDeclarations` on, build and watch it fail. Then add the return type `string` and build again, with no errors.

  One check runs `tsc -p .` and must print `ok`. Another looks for `label(n: number): string` in `dist/index.d.ts`, and must print exactly:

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
