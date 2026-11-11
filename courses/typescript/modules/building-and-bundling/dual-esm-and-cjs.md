---
id: dual-esm-and-cjs
title: "Dual ESM and CJS"
summary: "Some consumers `import` your package and some `require` it, and a library that wants to serve both ships its code twice — once as ES modules, once as CommonJS — from a single source. This lesson builds both formats by running `tsc` with two configs that differ only in `module`, reads the two very different outputs (`export function` versus `exports.add = add`), marks each output folder with its own `package.json` type, and wires up the `exports` map whose `import`, `require`, and `types` conditions send each consumer to the right file. It ends on the dual-package hazard — the reason to reach for this only when you truly need it."
minutes: 26
objectives:
  - "Explain why a library might ship both ESM and CommonJS"
  - "Build both formats from one source with two `tsc` configs"
  - "Read the difference between ESM and CJS emitted output"
  - "Mark each output folder's format with a `package.json` type"
  - "Route consumers with the `exports` map's `import`, `require`, and `types` conditions"
  - "Weigh the dual-package hazard before shipping two formats"
sources:
  - title: "Node.js: Packages — Conditional exports"
    url: https://nodejs.org/api/packages.html#conditional-exports
  - title: "Node.js: Dual CommonJS/ES module packages"
    url: https://nodejs.org/api/packages.html#dual-commonjses-module-packages
  - title: "TSConfig reference: module"
    url: https://www.typescriptlang.org/tsconfig/#module
resources:
  - title: "Node.js: Determining module system"
    url: https://nodejs.org/api/packages.html#determining-module-system
    kind: docs
    note: "How Node decides whether a `.js` file is ESM or CJS — the nearest `package.json` `type` field — which is why each output folder here gets its own."
  - title: "TSConfig reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "Turns on the `.d.ts` emit that both format builds here produce; the types condition in the exports map points at one of them."
---

## Two module systems, one package

JavaScript has two module systems in active use. **ES modules** use `import` and `export` and are the standard; **CommonJS** uses `require` and `module.exports` and is what Node ran for a decade. Most new code is ESM, but a great deal of installed code still `require`s its dependencies. A library author who wants to be usable from both worlds has a choice: ship ESM only and leave CommonJS consumers out, or ship **both formats** from one source so either `import` or `require` works.

Shipping both is more work and carries a real hazard, covered at the end — but when you need it, the mechanism is the same every time: compile the source twice with different `module` settings, put each build in its own folder, and let the `package.json` `exports` map hand each consumer the right one.

## Build it twice

The source is written once, in ordinary TypeScript. What changes between the two builds is a single compiler option, `module`: `esnext` keeps `import`/`export`, `commonjs` rewrites them to `require`/`exports`. Share everything else through a base config and override only `module` and `outDir`:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/dual/src

$ cd ~/lab/building-and-bundling/dual

$ cat > src/index.ts <<'EOF'
export function add(a: number, b: number): number {
  return a + b
}
EOF

$ cat > tsconfig.base.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "declaration": true,
    "target": "es2022",
    "strict": true
  },
  "include": ["src"]
}
EOF

$ cat > tsconfig.esm.json <<'EOF'
{
  "extends": "./tsconfig.base.json",
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "outDir": "dist/esm"
  }
}
EOF

$ cat > tsconfig.cjs.json <<'EOF'
{
  "extends": "./tsconfig.base.json",
  "compilerOptions": {
    "module": "commonjs",
    "outDir": "dist/cjs"
  }
}
EOF
```

Run each config in turn — `-p` points `tsc` at a named project file:

```console runnable
$ tsc -p tsconfig.esm.json

$ tsc -p tsconfig.cjs.json

$ find dist -type f | sort
dist/cjs/index.d.ts
dist/cjs/index.js
dist/cjs/package.json
dist/esm/index.d.ts
dist/esm/index.js
dist/esm/package.json
```

(The two `package.json` files come next.) The same `add` function now exists in two folders, compiled two ways. Read them side by side:

```console runnable
$ cat dist/esm/index.js
export function add(a, b) {
    return a + b;
}

$ cat dist/cjs/index.js
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.add = add;
function add(a, b) {
    return a + b;
}
```

The ESM build kept `export function`. The CommonJS build turned it into an assignment on `exports` and marked the module with `__esModule` so tools know it came from ESM source. Same behaviour, two dialects.

```quiz
id: dual-one-option
question: "You build the same source twice to get ESM and CommonJS. Which compiler option differs between the two builds?"
options:
  - text: "`module` — `esnext` keeps import/export, `commonjs` rewrites to require/exports"
    correct: true
  - "`target` — one build targets ES5, the other ES2022"
  - "`strict` — CommonJS needs it off"
  - "`declaration` — only ESM can emit `.d.ts`"
explain: "The format of the emitted modules is controlled by `module`. Set it to `esnext` for ES modules and `commonjs` for CommonJS, keep everything else the same, and point each build at its own `outDir`."
```

## Tell Node which folder is which

A `.js` file is not self-describing: Node decides whether it is ESM or CommonJS from the nearest `package.json` `type` field. Your output lives in `dist/esm` and `dist/cjs`, so give each folder a one-line `package.json` that names its format. This lets both builds keep the plain `.js` extension while Node still reads each correctly:

```console runnable
$ echo '{ "type": "module" }' > dist/esm/package.json

$ echo '{ "type": "commonjs" }' > dist/cjs/package.json
```

Now a file under `dist/esm` is treated as an ES module and one under `dist/cjs` as CommonJS, no matter what the root package says.

## The exports map routes each consumer

The last piece is the root `package.json`. Its `exports` field is a map of **conditions**: Node and bundlers pick a target based on how the package was loaded. `import` wins when someone writes `import ... from "addkit"`, `require` when they `require("addkit")`, and `types` is what the TypeScript compiler reads for the signatures. List `types` first so it is found before the runtime conditions:

```console runnable
$ cat > package.json <<'EOF'
{
  "name": "addkit",
  "version": "1.0.0",
  "type": "module",
  "types": "./dist/esm/index.d.ts",
  "exports": {
    ".": {
      "types": "./dist/esm/index.d.ts",
      "import": "./dist/esm/index.js",
      "require": "./dist/cjs/index.js"
    }
  },
  "files": ["dist"]
}
EOF
```

With that in place, an ESM consumer resolves to `dist/esm/index.js` and a CommonJS consumer to `dist/cjs/index.js`, from the one installed package. Prove both halves load and run:

```console runnable
$ node --input-type=module -e "import { add } from './dist/esm/index.js'; console.log('esm', add(2,3))"
esm 5

$ node --input-type=commonjs -e "const { add } = require('./dist/cjs/index.js'); console.log('cjs', add(2,3))"
cjs 5
```

One `import`, one `require`, both reaching the same function through the format each understands. How the compiler itself follows these conditions to find a package's types is the subject of [[module-resolution]].

```quiz
id: dual-exports-conditions
question: "In the `exports` map, what decides whether a consumer gets `dist/esm/index.js` or `dist/cjs/index.js`?"
options:
  - text: "The condition they match — `import` for an ESM `import`, `require` for a CommonJS `require`"
    correct: true
  - "The alphabetical order of the file paths"
  - "The file extension the consumer asks for"
  - "Whichever folder was built most recently"
explain: "`exports` conditions route by how the package is loaded. An `import` statement matches the `import` condition and gets the ESM file; a `require` call matches `require` and gets the CommonJS file. `types` is matched by the compiler for the declarations."
```

## The dual-package hazard

Shipping both formats has a subtle cost. If a single program ends up loading *both* your ESM build and your CommonJS build — say one dependency imports you and another requires you — it gets **two separate copies** of your module, with two separate sets of state. Any module-level variable, cache, or `instanceof` check now exists twice and the two do not agree. This is the **dual-package hazard**, and it is why dual publishing is something to do deliberately, not by default.

The honest modern advice: if you can, ship **ESM only** and let the ecosystem's shift to ES modules carry you. Reach for a dual build when you have real CommonJS consumers you cannot drop — and when you do, keep any shared state out of module scope so the two copies cannot diverge. [[publishing-a-package]] weighs this choice as part of preparing a real release.

```mistakes
- **Forgetting the per-folder `package.json`.** Without `{ "type": "commonjs" }` in `dist/cjs`, Node reads those files as ESM (if the root is `type: module`) and the `require` build fails to load. Mark each output folder.
- **Leaving `types` out or last in the exports map.** The compiler reads `exports` too; if no `types` condition resolves, consumers get your runtime JS with no declarations. List it first.
- **Shipping dual builds reflexively.** Two formats double the surface and invite the dual-package hazard. Prefer ESM-only unless real `require` consumers force your hand.
- **Putting mutable state in module scope of a dual package.** A cache or counter at module level exists once per format copy. If both load, the two disagree. Keep shared state out of module scope.
```

## Practice

```task
id: dual-build-both
title: Emit both formats from one source
goal: |
  Work in `~/lab/building-and-bundling/task-dual`. Put `export function shout(s: string): string` (returns the string uppercased) in `src/index.ts`. Write a base config and two configs that differ only in `module` and `outDir`: an ESM build to `dist/esm` (`"module": "esnext"`, `"moduleResolution": "bundler"`) and a CommonJS build to `dist/cjs` (`"module": "commonjs"`). Build both.

  After building, `dist/esm/index.js` must use `export` and `dist/cjs/index.js` must use `exports`. Confirm with:

  ```
  both-formats
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-dual/src
hints:
  - 'Share `rootDir`, `declaration`, `target` in a base config; override `module` and `outDir` in each.'
  - 'Build with `tsc -p tsconfig.esm.json` and `tsc -p tsconfig.cjs.json`.'
  - 'The ESM output contains `export function`; the CJS output contains `exports.shout`.'
checks:
  - name: The ESM build uses export syntax
    run: cd /home/learner/lab/building-and-bundling/task-dual && grep -q "export function shout" dist/esm/index.js && echo ok
    expect: ok
  - name: The CJS build uses exports/require syntax
    run: cd /home/learner/lab/building-and-bundling/task-dual && grep -q "exports.shout" dist/cjs/index.js && echo ok
    expect: ok
  - name: Both builds exist and differ in format
    run: cd /home/learner/lab/building-and-bundling/task-dual && grep -q "export function" dist/esm/index.js && grep -q "\"use strict\"" dist/cjs/index.js && echo both-formats
    expect: both-formats
solution: |
  mkdir -p ~/lab/building-and-bundling/task-dual/src
  cd ~/lab/building-and-bundling/task-dual
  cat > src/index.ts <<'EOF'
  export function shout(s: string): string {
    return s.toUpperCase()
  }
  EOF
  cat > tsconfig.base.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "declaration": true,
      "target": "es2022",
      "strict": true
    },
    "include": ["src"]
  }
  EOF
  cat > tsconfig.esm.json <<'EOF'
  {
    "extends": "./tsconfig.base.json",
    "compilerOptions": { "module": "esnext", "moduleResolution": "bundler", "outDir": "dist/esm" }
  }
  EOF
  cat > tsconfig.cjs.json <<'EOF'
  {
    "extends": "./tsconfig.base.json",
    "compilerOptions": { "module": "commonjs", "outDir": "dist/cjs" }
  }
  EOF
  tsc -p tsconfig.esm.json
  tsc -p tsconfig.cjs.json
  grep -q "export function" dist/esm/index.js && grep -q "\"use strict\"" dist/cjs/index.js && echo both-formats
```

```task
id: dual-exports-map
title: Route both with an exports map
goal: |
  Still in `~/lab/building-and-bundling/task-dual`, mark each output folder with its format (`{ "type": "module" }` in `dist/esm`, `{ "type": "commonjs" }` in `dist/cjs`) and write a root `package.json` for a package named `shoutkit` whose `exports` map has `types`, `import`, and `require` conditions pointing into the right folders. Then load each format and confirm it runs.

  Importing the ESM build and requiring the CJS build must both print `HELLO`:

  ```
  HELLO
  HELLO
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-dual
hints:
  - 'Give `dist/cjs` its own `{ "type": "commonjs" }` so Node reads it as CommonJS.'
  - 'In `exports."."`, list `types` first, then `import`, then `require`.'
  - 'Test with `node --input-type=module` and `node --input-type=commonjs`.'
checks:
  - name: Each output folder declares its format
    run: cd /home/learner/lab/building-and-bundling/task-dual && grep -q module dist/esm/package.json && grep -q commonjs dist/cjs/package.json && echo ok
    expect: ok
  - name: The exports map routes both conditions
    run: cd /home/learner/lab/building-and-bundling/task-dual && node -e "const e=require('./package.json').exports['.'];console.log(e.import&&e.require&&e.types?'routed':'missing')"
    expect: routed
  - name: Both formats load and run
    run: cd /home/learner/lab/building-and-bundling/task-dual && node --input-type=module -e "import { shout } from './dist/esm/index.js'; console.log(shout('hello'))" && node --input-type=commonjs -e "console.log(require('./dist/cjs/index.js').shout('hello'))"
    expect: |
      HELLO
      HELLO
solution: |
  cd ~/lab/building-and-bundling/task-dual
  echo '{ "type": "module" }' > dist/esm/package.json
  echo '{ "type": "commonjs" }' > dist/cjs/package.json
  cat > package.json <<'EOF'
  {
    "name": "shoutkit",
    "version": "1.0.0",
    "type": "module",
    "types": "./dist/esm/index.d.ts",
    "exports": {
      ".": {
        "types": "./dist/esm/index.d.ts",
        "import": "./dist/esm/index.js",
        "require": "./dist/cjs/index.js"
      }
    },
    "files": ["dist"]
  }
  EOF
  node --input-type=module -e "import { shout } from './dist/esm/index.js'; console.log(shout('hello'))"
  node --input-type=commonjs -e "console.log(require('./dist/cjs/index.js').shout('hello'))"
```
