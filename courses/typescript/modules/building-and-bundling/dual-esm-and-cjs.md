---
id: dual-esm-and-cjs
title: "Dual ESM and CJS"
summary: "Some code loads your package with `import` and some with `require`. A library that wants to serve both ships its code twice from a single source, once as ES modules and once as CommonJS. This lesson builds both formats by running `tsc` with two configs that differ only in `module`, and reads the two outputs, `export function` in one and `exports.add = add` in the other. It marks each output folder with its own `package.json` type and writes the `exports` map whose `import`, `require` and `types` conditions send each caller to the right file. It ends on the dual package hazard, the reason to build both formats only when you need them."
minutes: 26
objectives:
  - "Explain why a library might ship both ESM and CommonJS"
  - "Build both formats from one source with two `tsc` configs"
  - "Read the difference between the ESM and the CommonJS output"
  - "Mark the format of each output folder with a `package.json` type"
  - "Route each caller with the `import`, `require` and `types` conditions of the `exports` map"
  - "Weigh the dual package hazard before shipping two formats"
sources:
  - title: "Node.js: Conditional exports"
    url: https://nodejs.org/api/packages.html#conditional-exports
  - title: "Node.js: Dual CommonJS/ES module packages"
    url: https://nodejs.org/api/packages.html#dual-commonjses-module-packages
  - title: "TSConfig Reference: module"
    url: https://www.typescriptlang.org/tsconfig/#module
resources:
  - title: "Node.js: Determining module system"
    url: https://nodejs.org/api/packages.html#determining-module-system
    kind: docs
    note: "How Node decides whether a `.js` file is ESM or CommonJS from the `type` field of the nearest `package.json`, which is why each output folder here gets its own."
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "Turns on the `.d.ts` output that both builds here produce. The `types` condition in the `exports` map points at one of them."
---

## Two module systems, one package

JavaScript has two module systems in active use. ES modules use `import` and `export` and are the standard. CommonJS uses `require` and `module.exports`, and it is what Node ran for a decade. Most new code is ESM, but a lot of installed code still loads its dependencies with `require`. The author of a library has a choice. They can ship ESM only, or ship both formats from one source so that both `import` and `require` work.

Shipping both is more work and carries a real hazard, which the end of this lesson covers. When you need it, the method is the same every time. Compile the source twice with different `module` settings, put each build in its own folder and let the `exports` map in `package.json` hand each caller the right one.

## Build it twice

You write the source once, in ordinary TypeScript. One compiler option changes between the two builds, `module`. With `esnext`, the output keeps `import` and `export`. With `commonjs`, the output uses `require` and `exports` instead. Share everything else through a base config, and override only `module` and `outDir`.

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

The commands print nothing. The base config holds the settings that both builds share. `rootDir` is `src`, `declaration` turns on the `.d.ts` output, `target` is ES2022 and `strict` is on. Each of the other two configs extends the base with `extends` and sets its own `module` and `outDir`. The ESM build also sets `moduleResolution` to `bundler`, which works with `esnext` output. The CommonJS build leaves `moduleResolution` at its default.

Run each config in turn. `-p` points `tsc` at a named project file.

```console runnable
$ tsc -p tsconfig.esm.json

$ tsc -p tsconfig.cjs.json

$ find dist -type f | sort
dist/cjs/index.d.ts
dist/cjs/index.js
dist/esm/index.d.ts
dist/esm/index.js
```

Both `tsc` runs print nothing, because the code compiles. `find dist -type f` lists every file under `dist`, and `sort` puts them in a fixed order. Each build wrote two files, the JavaScript in `index.js` and the declarations in `index.d.ts`. The same `add` function now exists in two folders, compiled two ways. Read the two JavaScript files side by side.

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

The ESM build kept `export function`. The CommonJS build reads differently, line by line:

- `"use strict";` turns on strict mode, which an ES module has without asking.
- `Object.defineProperty(exports, "__esModule", { value: true });` marks the module as compiled from ESM source, so that tools which load it know how to treat a default import.
- `exports.add = add;` puts the function on the `exports` object, which is how CommonJS exports a name. The assignment sits above the function, because a function declaration is hoisted.
- `function add(a, b)` is the function itself, with its types erased.

The behavior is the same in two dialects.

```quiz
id: dual-one-option
question: "You build the same source twice to get ESM and CommonJS. Which compiler option differs between the two builds?"
options:
  - text: "`module`, because `esnext` keeps `import` and `export`, and `commonjs` turns them into `require` and `exports`"
    correct: true
  - "`target`, because one build targets ES5 and the other ES2022"
  - "`strict`, because CommonJS needs it off"
  - "`declaration`, because only ESM can emit `.d.ts`"
explain: "`module` controls the format of the emitted modules. Set it to `esnext` for ES modules and to `commonjs` for CommonJS, keep everything else the same and point each build at its own `outDir`."
```

## Tell Node which folder is which

A `.js` file does not say which format it uses. Node decides whether it is ESM or CommonJS from the `type` field of the nearest `package.json`. Your output lives in `dist/esm` and `dist/cjs`, so give each folder a `package.json` of one line that names its format. Both builds can then keep the plain `.js` extension, and Node still reads each one correctly.

```console runnable
$ echo '{ "type": "module" }' > dist/esm/package.json

$ echo '{ "type": "commonjs" }' > dist/cjs/package.json
```

The two `echo` commands print nothing. A file under `dist/esm` is now read as an ES module and a file under `dist/cjs` as CommonJS, whatever the root package says.

## The exports map routes each caller

The last piece is the root `package.json`. Its `exports` field is a map of *conditions*, and Node and bundlers pick a target based on how the package was loaded. `import` matches when someone writes `import ... from "addkit"`, and `require` matches when they write `require("addkit")`. `types` is what the TypeScript compiler reads for the signatures. List `types` first, so that the compiler finds it before the runtime conditions.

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

The command prints nothing. The other fields matter too:

- `"type": "module"` makes ESM the default for `.js` files in the package, which the marker in `dist/cjs` overrides.
- The top-level `types` field is for tools that do not read `exports`.
- `files` lists what npm puts in the published package, here only `dist`.

With that in place, a caller that uses `import` resolves to `dist/esm/index.js`, and a caller that uses `require` resolves to `dist/cjs/index.js`, from the one installed package. Both conditions here share the declarations from the ESM build, which is enough for this lesson, because the two `.d.ts` files are the same. A stricter map nests a `types` inside each condition, so that each format gets the declarations that sit beside its own JavaScript:

```json
{
  "exports": {
    ".": {
      "import": {
        "types": "./dist/esm/index.d.ts",
        "default": "./dist/esm/index.js"
      },
      "require": {
        "types": "./dist/cjs/index.d.ts",
        "default": "./dist/cjs/index.js"
      }
    }
  }
}
```

Prove that both halves load and run.

```console runnable
$ node --input-type=module -e "import { add } from './dist/esm/index.js'; console.log('esm', add(2,3))"
esm 5

$ node --input-type=commonjs -e "const { add } = require('./dist/cjs/index.js'); console.log('cjs', add(2,3))"
cjs 5
```

`--input-type=module` tells `node -e` to run the code as an ES module, and `--input-type=commonjs` runs it as CommonJS. The first command prints `esm 5` and the second prints `cjs 5`. One `import` and one `require` reach the same function, each through the format that it understands. These two commands load the files by path. A caller that imports the package by its name, `addkit`, goes through the `exports` map instead. [[module-resolution]] covers how the compiler follows these conditions to find the types of a package.

```quiz
id: dual-exports-conditions
question: "In the `exports` map, what decides whether a caller gets `dist/esm/index.js` or `dist/cjs/index.js`?"
options:
  - text: "The condition that the caller matches, because an `import` matches `import` and a `require` matches `require`"
    correct: true
  - "The alphabetical order of the file paths, because Node sorts the targets"
  - "The file extension that the caller asks for, because `.js` picks the ESM build"
  - "The folder built most recently, because Node prefers newer files"
explain: "`exports` conditions route by how the package is loaded. An `import` statement matches the `import` condition and gets the ESM file, and a `require` call matches `require` and gets the CommonJS file. The compiler matches `types` for the declarations."
```

## The dual package hazard

Shipping both formats has a subtle cost. Say one dependency of a program imports your package and another requires it. The program then loads both your ESM build and your CommonJS build, so it gets two separate copies of your module, with two separate sets of state. Any variable at module level, any cache and any `instanceof` check now exists twice, and the two copies do not agree. This is the *dual package hazard*, and it is why you publish both formats on purpose, not by default.

The usual advice today is to ship ESM only if you can. Node 20.19, Node 22.12 and later can also `require()` an ES module that has no top-level `await`, so CommonJS code on a current Node can load a package that ships only ESM. Build both formats when you have CommonJS callers that you cannot drop, such as code on an older Node. When you do, keep any shared state out of module scope, so that the two copies cannot drift apart. [[publishing-a-package]] weighs this choice as part of preparing a real release.

```mistakes
- **Forgetting the `package.json` in each output folder.** When the root says `"type": "module"` and `dist/cjs` has no `{ "type": "commonjs" }`, Node reads those files as ES modules. Loading the CommonJS build then fails with `ReferenceError: exports is not defined in ES module scope`. Mark each output folder.
- **Listing `types` after `import` and `require`.** The compiler matches the runtime conditions too, and the first match wins. With `import` first, the compiler resolves the JavaScript file and uses whatever `.d.ts` sits beside it. List `types` first, so that the compiler reads the declarations that you meant.
- **Shipping both formats by habit.** Two formats double what you maintain and invite the dual package hazard. Prefer ESM only, unless real callers that use `require` force your hand.
- **Putting mutable state in module scope of a dual package.** A cache or counter at module level exists once in each format. If both load, the two disagree. Keep shared state out of module scope.
```

## Practice

```task
id: dual-build-both
title: Emit both formats from one source
goal: |
  Work in `~/lab/building-and-bundling/task-dual`. Put `export function shout(s: string): string` in `src/index.ts`, and make it return the string in uppercase. Write a base config and two configs that differ in `module` and `outDir`. The ESM build writes to `dist/esm` with `"module": "esnext"` and `"moduleResolution": "bundler"`. The CommonJS build writes to `dist/cjs` with `"module": "commonjs"`. Build both.

  One check looks for `export function shout` in `dist/esm/index.js` and prints `ok`. Another looks for `exports.shout` in `dist/cjs/index.js` and prints `ok`. The last looks for `export function` in the ESM build and `"use strict"` in the CommonJS build, and must print exactly:

  ```
  both-formats
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-dual/src
hints:
  - 'Share `rootDir`, `declaration` and `target` in a base config, and override `module` and `outDir` in each build config.'
  - 'Build with `tsc -p tsconfig.esm.json` and `tsc -p tsconfig.cjs.json`.'
  - 'The ESM output contains `export function`, and the CommonJS output contains `exports.shout`.'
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
  Work in `~/lab/building-and-bundling/task-dual`, which still holds the project from the last task. Mark each output folder with its format, `{ "type": "module" }` in `dist/esm` and `{ "type": "commonjs" }` in `dist/cjs`. Write a root `package.json` for a package named `shoutkit`, whose `exports` map has `types`, `import` and `require` conditions that point into the right folders. Then load each format and confirm that it runs.

  One check looks for the format in each folder marker and prints `ok`. Another reads the `exports` map and must print `routed`. The last imports the ESM build and requires the CommonJS build, and must print exactly:

  ```
  HELLO
  HELLO
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/task-dual
hints:
  - 'Give `dist/cjs` its own `{ "type": "commonjs" }` so Node reads it as CommonJS.'
  - 'In the `"."` entry of `exports`, list `types` first, then `import`, then `require`.'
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
