---
id: emitting-declarations
title: "Emitting declarations"
summary: "When you publish a TypeScript library, its users need its types, and the compiler generates them for you. `--declaration` emits a `.d.ts` beside every `.js`, so a package ships its runtime code and its API from one build. This lesson builds a small library into an output folder with `--declaration --outDir` and reads the `.js` and `.d.ts` pair that it produces. It then shows how the compiler of a user finds the declaration, splits the types into their own folder with `--declarationDir` and points a `types` field in `package.json` at them."
minutes: 26
objectives:
  - "Emit a `.d.ts` beside each `.js` with `--declaration`"
  - "Send the build to a folder with `--outDir`"
  - "Read the runtime file and the declaration that a build produces"
  - "Know when the compiler finds a declaration beside `main` and when a package needs a `types` field"
  - "Separate declarations into their own folder with `--declarationDir`"
sources:
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
  - title: "TSConfig Reference: declarationDir"
    url: https://www.typescriptlang.org/tsconfig/#declarationDir
  - title: "TSConfig Reference: emitDeclarationOnly"
    url: https://www.typescriptlang.org/tsconfig/#emitDeclarationOnly
resources:
  - title: "TypeScript Handbook: Publishing"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/publishing.html
    kind: docs
    note: "How to ship types with a package from start to finish. It covers where the `.d.ts` goes, how `types` and `exports` point at it, and the choice between bundling types and publishing them to DefinitelyTyped."
  - title: "TSConfig Reference: outDir"
    url: https://www.typescriptlang.org/tsconfig/#outDir
    kind: reference
    note: "The flag that sends compiled output to a build folder instead of beside the source. With `declaration`, it keeps the `src` folder of a library clean and puts everything to publish in `dist`."
---

## Types are part of what you ship

A published TypeScript library is JavaScript, because JavaScript is what runs. A typed library ships its `.d.ts` files too, so that the compiler of someone who installs it knows the API without seeing your source. You do not write those declaration files by hand. The compiler generates them from the same source that it compiles when you add one flag, `--declaration`.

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

Two files came out of one. `--outDir dist` put the build in its own folder instead of beside the source, and `--declaration` made the compiler emit `geometry.d.ts` next to `geometry.js`. A real build uses `--outDir` so that `src` stays clean and `dist` holds everything to publish.

## The two halves of the build

Read what landed in `dist`. The `.js` is the runtime half, the two functions compiled to plain JavaScript with the types removed:

```console runnable
$ cat dist/geometry.js
export function area(r) {
    return r.width * r.height;
}
export function perimeter(r) {
    return 2 * (r.width + r.height);
}
```

`interface Rect` is gone from the `.js`, because an interface has no runtime value and compiles to nothing. It survives in the `.d.ts`, beside the signatures of the two functions:

```console runnable
$ cat dist/geometry.d.ts
export interface Rect {
    width: number;
    height: number;
}
export declare function area(r: Rect): number;
export declare function perimeter(r: Rect): number;
```

This is the file that the compiler of a user reads. It has the full public API, with the shape of `Rect` and both function signatures, and none of the bodies. Ship `dist/geometry.js` and `dist/geometry.d.ts` together, and someone who installs your package gets working code and full type-checking, with completion for `area`, `perimeter` and every field of `Rect`.

## How users find the types

Emitting the `.d.ts` is half the job. The compiler of a user also has to find it. When a package has no `types` field, the compiler takes the `main` file, here `dist/geometry.js`, and looks for a declaration with the same name beside it, `dist/geometry.d.ts`. The build above already puts the two files side by side, so that lookup works. Many packages still name the declaration in a `types` field next to `main`, which also accepts the older name `typings`:

```json
{
  "name": "geometry",
  "version": "1.0.0",
  "main": "dist/geometry.js",
  "types": "dist/geometry.d.ts"
}
```

`main` points at the runtime entry, and `types` points at the declaration entry. When someone writes `import { area } from "geometry"`, Node reads `main` to find the code, and the compiler reads `types` to find the API. The `types` field is required when the declaration does not sit beside `main` with the same name, which the next section shows. A package whose declaration the compiler cannot find is the untyped package from the previous lesson, the one that makes a user write an ambient `declare module` or install `@types`.

```quiz
id: emit-types-field
question: "A package has `\"main\": \"dist/index.js\"` and puts its declaration at `types/index.d.ts`. What lets the compiler of a user find the declaration?"
options:
  - text: "A `types` field in `package.json` that points at `types/index.d.ts`, because without one the compiler looks only beside `main`"
    correct: true
  - "Nothing, because the compiler searches every folder of a package for a `.d.ts`"
  - "The user has to copy the `.d.ts` into their own project, because packages cannot carry types"
  - "Moving the `.d.ts` to the root of the package, because the compiler always looks there first"
explain: "Without a `types` field, the compiler looks for a `.d.ts` with the same name beside the `main` file, here `dist/index.d.ts`. The declaration is somewhere else, so the package looks untyped and the import gives `TS7016`. A `types` field names the declaration wherever it is."
```

## Types in their own folder

Sometimes you want the declarations apart from the JavaScript, such as a `types` folder beside a `dist` folder. `--declarationDir` sends every `.d.ts` to its own folder, and adding `--emitDeclarationOnly` emits only the types:

```console runnable
$ tsc --declaration --emitDeclarationOnly --declarationDir types geometry.ts

$ ls types
geometry.d.ts
```

Only `types/geometry.d.ts` came out. There is no `.js`, because `--emitDeclarationOnly` skipped the runtime half, and the declaration went to `types/` because `--declarationDir` sent it there. You use this layout when a bundler builds your JavaScript and you want the compiler only for the types. The bundler writes `dist`, `tsc` writes `types`, and `package.json` points at each.

Now the declaration no longer sits beside `main`, so a package with this layout needs a `types` field. Install the build as a package named `geometry` in `node_modules`, with only `main` in its `package.json`, and import it:

```console runnable
$ mkdir -p node_modules/geometry/dist node_modules/geometry/types

$ cp dist/geometry.js node_modules/geometry/dist/

$ cp types/geometry.d.ts node_modules/geometry/types/

$ cat > node_modules/geometry/package.json <<'EOF'
{ "name": "geometry", "version": "1.0.0", "main": "dist/geometry.js" }
EOF

$ cat > use.ts <<'EOF'
import { area } from "geometry"
console.log(area({ width: 2, height: 3 }))
EOF

$ tsc --noEmit use.ts
use.ts(1,22): error TS7016: Could not find a declaration file for module 'geometry'. '/home/learner/lab/declaration-files/emit/node_modules/geometry/dist/geometry.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/geometry` if it exists or add a new declaration (.d.ts) file containing `declare module 'geometry';`
```

The compiler found `dist/geometry.js` through `main` and looked for `dist/geometry.d.ts` beside it. That file does not exist, so the package looks untyped, and the import at `(1,22)` gives the same `TS7016` as the previous lesson. Add a `types` field that points at the declaration, and check again:

```console runnable
$ cat > node_modules/geometry/package.json <<'EOF'
{ "name": "geometry", "version": "1.0.0", "main": "dist/geometry.js", "types": "types/geometry.d.ts" }
EOF

$ tsc --noEmit use.ts
```

`tsc` printed nothing, so the import now has the types from `types/geometry.d.ts`.

```quiz
id: emit-declarationdir
question: "What does `tsc --declaration --emitDeclarationOnly --declarationDir types geometry.ts` produce?"
options:
  - text: "Only `types/geometry.d.ts`, because the flags emit only the declaration and send it to the `types` folder"
    correct: true
  - "Both `geometry.js` and `geometry.d.ts` in the `types` folder, because `--declarationDir` moves the whole build"
  - "A single `types.d.ts` that combines every input, because the folder name becomes the file name"
  - "Nothing, because `--emitDeclarationOnly` and `--declarationDir` conflict"
explain: "`--declaration` turns on `.d.ts` output, `--emitDeclarationOnly` skips the `.js` and `--declarationDir` sends the declaration to `types/`. The result is the declaration alone, in its own folder."
```

```mistakes
- **Publishing the `.js` without the `.d.ts`.** The code runs, but every user gets `TS7016` or `any` and has to write their own declarations. Emit the types and ship them too.
- **Moving the declarations away from `main` without a `types` field.** The compiler looks for the `.d.ts` beside the `main` file. When the types live in another folder, only the `types` field tells the compiler where they are, and without it the import gives `TS7016`.
- **Committing `dist` to source control.** The build is generated. Emit it when you publish, and keep `src` as the source of truth.
- **Expecting `--declaration` alone to skip the JavaScript.** It emits the `.d.ts` and the `.js`. Add `--emitDeclarationOnly` when you want only the types.
```

## Practice

```task
id: emit-paired-build
title: Build a library with paired declarations
goal: |
  Work in `~/lab/declaration-files/emit-task`. The setup writes a `temp.ts` library that exports `toF` and `toC`. Compile it with declarations into a `build` folder, so that both `build/temp.js` and `build/temp.d.ts` are produced.

  The check runs `tsc --declaration --outDir build temp.ts` and prints `both` only if both files exist. A second check looks for `export declare function toF(c: number): number;` in `build/temp.d.ts` and confirms that it has no `return`. The output of the first check must be exactly:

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
  - 'Afterward `build/` holds both `temp.js` and `temp.d.ts`.'
checks:
  - name: Both the JavaScript and the declaration are emitted to build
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
  Work in `~/lab/declaration-files/types-task`. The setup writes a `color.ts` library. Emit only its declarations, with no JavaScript, into a `dts` folder by using `--emitDeclarationOnly` and `--declarationDir`.

  The check runs `tsc --declaration --emitDeclarationOnly --declarationDir dts color.ts` and prints `ok` only if `dts/color.d.ts` exists and `dts/color.js` does not. A second check looks for `interface Rgb` in `dts/color.d.ts`. The output of the first check must be exactly:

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
  - 'Combine three flags, `--declaration --emitDeclarationOnly --declarationDir dts`.'
  - 'The `.d.ts` goes to `dts/`, and no `.js` is emitted at all.'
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
