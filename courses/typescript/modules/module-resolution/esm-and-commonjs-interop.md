---
id: esm-and-commonjs-interop
title: "ESM and CommonJS interop"
summary: "Many packages that you depend on are CommonJS and many are ES modules, and your TypeScript has to import cleanly from both. That bridge is called interop, and in TypeScript 7 it can no longer be turned off. This lesson meets the `TS5108` error that proves `esModuleInterop` stays on, and default-imports a real CommonJS `export =` module to see what the interop gives you. Then it looks at the old `import = require` form and the `TS1202` that it raises against plain ES module output."
minutes: 27
objectives:
  - "Explain what `esModuleInterop` does and why TypeScript 7 made it permanent"
  - "Recognize `TS5108` for `esModuleInterop: false` and remove the option"
  - "Default-import a CommonJS `export =` module and see it type-check and run"
  - "Read the interop helper that the compiler writes into CommonJS output"
  - "Know where the `import = require` syntax works and when it raises `TS1202`"
  - "Choose a normal ESM import over `import = require` in new code"
sources:
  - title: "TSConfig Reference: esModuleInterop"
    url: https://www.typescriptlang.org/tsconfig/#esModuleInterop
  - title: "TypeScript Handbook: Interoperability rules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#interoperability-rules
  - title: "Node.js: Interoperability with CommonJS"
    url: https://nodejs.org/api/esm.html#interoperability-with-commonjs
resources:
  - title: "TypeScript Handbook: Modules theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
    kind: docs
    note: "Why the two module systems differ and what a default import means to each. It is the background for the `export =` and default import examples in this lesson."
  - title: "TypeScript 5.0 Release Notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#verbatimmodulesyntax
    kind: reference
    note: "The release that added `verbatimModuleSyntax`, a flag that controls how import and export statements are emitted. It is the next step once interop makes sense."
---

## Two module systems, one program

JavaScript has two module systems that were not designed to work together. *CommonJS*, or CJS, is the older one. It imports with `require()` and exports with `module.exports =`, and a large share of npm still ships it. *ES modules*, or ESM, is the standard, with `import` and `export`, and new code is written in it. Your TypeScript sits on top of both. You write ESM, the syntax that [[modules]] covers, and you import packages that might be either.

The friction is the default import. A CommonJS module assigns one value to `module.exports`, and CommonJS has no idea of a default export. When you write `import express from "express"` against such a module, something has to map that single `module.exports` value onto the default binding that your ESM code expects. That mapping is *interop*, and the compiler option that governs it is `esModuleInterop`.

## esModuleInterop is always on now

For years, `esModuleInterop` was a flag that you turned on, and turning it off changed how default imports of CommonJS behaved. TypeScript 7 ends that. The interop is permanent, and the option can no longer be set to `false`. Try it, and the compiler rejects the configuration itself:

```console runnable
$ mkdir -p ~/lab/module-resolution/interop

$ cd ~/lab/module-resolution/interop

$ cat > package.json <<'EOF'
{ "name": "interop-demo", "type": "module" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "esModuleInterop": false,
    "noEmit": true
  }
}
EOF

$ cat > main.ts <<'EOF'
export const x = 1
EOF

$ tsc
tsconfig.json(5,24): error TS5108: Option 'esModuleInterop=false' has been removed. Please remove it from your configuration.
```

The commands before `tsc` print nothing. The source file does not matter here, since `export const x = 1` has no imports at all. `TS5108` comes from `tsconfig.json`, at `(5,24)`, the `false` on line 5. The `false` value for a removed option is itself the error. The fix is to delete the line. With it gone, or set to `true`, which is now its only meaning, the interop that you used to opt into is always there. Its partner flag, `allowSyntheticDefaultImports`, went the same way. Setting it to `false` raises the same error, `Option 'allowSyntheticDefaultImports=false' has been removed.`

```quiz
id: ei-ts5108
question: "In TypeScript 7, what does setting `\"esModuleInterop\": false` produce?"
options:
  - text: "`TS5108`, because the option has been removed and the interop is permanent"
    correct: true
  - "Nothing, because the setting still disables interop"
  - "A runtime error, because the check happens when the program starts"
  - "`TS2835`, because a missing extension is reported instead"
explain: "`esModuleInterop` can no longer be turned off in TypeScript 7. The `false` value belongs to a removed option and raises `TS5108` from the config, and the interop behavior is always on."
```

## What the always-on interop gives you

To see the interop working, import a real CommonJS package the ESM way. Build a small `legacy` package whose declaration uses `export =`, which is how TypeScript says that the single export of a module is this value. That is the shape of a CommonJS module that sets `module.exports =`. Then default-import it from an ES module:

```console runnable
$ mkdir -p ~/lab/module-resolution/interop/node_modules/legacy

$ cd ~/lab/module-resolution/interop

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "noEmit": true
  }
}
EOF

$ cat > node_modules/legacy/package.json <<'EOF'
{ "name": "legacy", "version": "1.0.0", "main": "index.js", "types": "index.d.ts" }
EOF

$ cat > node_modules/legacy/index.js <<'EOF'
module.exports = function greet(name) {
  return "hello, " + name
}
EOF

$ cat > node_modules/legacy/index.d.ts <<'EOF'
declare function greet(name: string): string
export = greet
EOF

$ cat > main.ts <<'EOF'
import greet from "legacy"
console.log(greet("switchyard"))
EOF

$ tsc

$ echo "exit $?"
exit 0

$ tsx main.ts
hello, switchyard
```

The commands before `tsc` print nothing. `tsc` prints nothing, `echo` prints `exit 0`, and `tsx` prints `hello, switchyard`. The `legacy` package exports a single function, through `export =` in its types and `module.exports =` in its code. It has no `export default` anywhere, yet the default import works. That is the interop. It builds a default binding from the single CommonJS export, so your `import greet` lands on the function. Before TypeScript 7, the flag was off by default in a project that emitted CommonJS, and this import raised `TS1259`, which said that the module could only be default-imported using the `esModuleInterop` flag. Now the flag is always on, and that error is gone.

When the output is CommonJS, the compiler writes the interop into the emitted file. Compile the same import to CommonJS in a new folder to see it:

```console runnable
$ mkdir -p ~/lab/module-resolution/cjs-out/node_modules

$ cd ~/lab/module-resolution/cjs-out

$ cp -r ../interop/node_modules/legacy node_modules/

$ cat > package.json <<'EOF'
{ "name": "cjs-out", "type": "commonjs" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "commonjs",
    "outDir": "dist"
  }
}
EOF

$ cat > main.ts <<'EOF'
import greet from "legacy"
console.log(greet("switchyard"))
EOF

$ tsc

$ cat dist/main.js
"use strict";
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const legacy_1 = __importDefault(require("legacy"));
console.log((0, legacy_1.default)("switchyard"));

$ node dist/main.js
hello, switchyard
```

The commands before `cat` print nothing, `tsc` included. `dist/main.js` holds the interop:

- `"use strict";` opens every CommonJS file that the compiler emits.
- `__importDefault` is the interop helper. If the loaded module carries the `__esModule` mark, it was compiled from ESM and already has a real `default`, so the helper returns it unchanged. Otherwise, it wraps the value as `{ "default": mod }`. The `(this && this.__importDefault) ||` part reuses a copy of the helper if one is already defined.
- The `Object.defineProperty` line puts the `__esModule` mark on the exports of this file, so that other compiled code reads its default correctly.
- `const legacy_1 = __importDefault(require("legacy"));` loads the package and wraps the function, so `legacy_1.default` is the function.
- `(0, legacy_1.default)("switchyard")` calls that function. The `(0, ...)` form calls it without `legacy_1` as `this`, the way a plain imported function is called.

`node` prints `hello, switchyard`. With ES module output, as in the `interop` folder, the compiler writes no helper, and Node itself forms the default from `module.exports` at runtime.

The same interop shapes a namespace import. `import * as legacy from "legacy"` gives you a namespace object, not the raw function in `module.exports`, and the function sits under its `default` property. Go back to the `interop` folder to see it:

```console runnable
$ cd ~/lab/module-resolution/interop

$ cat > ns.ts <<'EOF'
import * as legacy from "legacy"
console.log(typeof legacy, typeof legacy.default)
console.log(legacy.default("switchyard"))
EOF

$ tsc

$ tsx ns.ts
object function
hello, switchyard
```

The commands before `tsx` print nothing, `tsc` included. `tsx` prints `object function`, the types of the namespace and of its `default`, and then `hello, switchyard` from the call. Calling the namespace itself, as `legacy("switchyard")`, fails with `TS2349: This expression is not callable.`, because the namespace is an object and its type has no call signature. So default and namespace imports of CommonJS behave the sensible way, with no configuration.

## The old form, import = require

Before interop existed, TypeScript had its own syntax for loading a CommonJS module, `import x = require("...")`. You still see it, and it still has one real use, in a file that must load a module through `require()`. But it collides with plain ES module output. Ask the compiler for ES modules with `module: esnext`, and the statement is rejected:

```console runnable
$ mkdir -p ~/lab/module-resolution/escape

$ cd ~/lab/module-resolution/escape

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "noEmit": true
  }
}
EOF

$ cat > util.ts <<'EOF'
export const greeting = "hi"
EOF

$ cat > main.ts <<'EOF'
import util = require("./util")
console.log(util.greeting)
EOF

$ tsc
main.ts(1,1): error TS1202: Import assignment cannot be used when targeting ECMAScript modules. Consider using 'import * as ns from "mod"', 'import {a} from "mod"', 'import d from "mod"', or another module format instead.
```

The commands before `tsc` print nothing. The position `(1,1)` is the start of the `import` statement. `TS1202` is blunt about the fix. When the output is a plain ES module, write a real `import`, in one of the three forms that the message lists. The `import = require` form needs a `require` to emit. In CommonJS output, such as a `.cts` file, it becomes a plain `require()` call. Under the Node modes, the compiler accepts it even in an ES module file, because it can build a `require` there with the `createRequire` function from Node:

```console runnable
$ mkdir -p ~/lab/module-resolution/escape-node

$ cd ~/lab/module-resolution/escape-node

$ cat > package.json <<'EOF'
{ "type": "module" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "outDir": "dist"
  }
}
EOF

$ cat > util.cts <<'EOF'
export const greeting = "hi"
EOF

$ cat > main.ts <<'EOF'
import util = require("./util.cjs")
console.log(util.greeting)
EOF

$ tsc

$ cat dist/main.js
import { createRequire as _createRequire } from "module";
const __require = _createRequire(import.meta.url);
const util = __require("./util.cjs");
console.log(util.greeting);

$ node dist/main.js
hi
```

The commands before `cat` print nothing, `tsc` included, and `tsc` writes `dist/main.js` and `dist/util.cjs`. The first two lines of `main.js` build a `require` function for this file from `import.meta.url`, the address of the file. The third line loads `util.cjs` through it, and `node` prints `hi`. So the form still works under the Node modes. But interop now makes ordinary default and namespace imports of CommonJS work, so you rarely need it in new code.

```quiz
id: ei-ts1202
question: "Under `module: esnext`, why does `import util = require(\"./util\")` raise `TS1202`?"
options:
  - text: "The emitted `require()` call, because plain ES module output has no `require`, so you write a normal `import`"
    correct: true
  - "A missing type, because `require` is not a function in TypeScript"
  - "A missing extension, because `./util` must end in `.js`"
  - "A missing default, because the module has no default export"
explain: "`import = require` is the old syntax for loading CommonJS and emits a `require()` call. Plain ES module output has no `require`, so `TS1202` fires and suggests a normal `import`. The form works where the emit is CommonJS, and under the Node modes, where the compiler builds a `require` with `createRequire`."
```

```mistakes
- **Trying to set `esModuleInterop: false`.** It is a removed option in TypeScript 7 and raises `TS5108`. Delete the line, because interop is permanent.
- **Reaching for `import = require` in new ESM code.** It raises `TS1202` against plain ES module output, and under the Node modes it only adds a `createRequire` wrapper. A normal default or namespace import works, thanks to interop.
- **Assuming that a CommonJS package has a real default export.** It does not, and interop builds one from `module.exports`. That is why `import x from "cjs-pkg"` works, not because the package wrote `export default`.
- **Expecting interop to change how a package loads.** It shapes how the types line up and how the default binding is formed. With ES module output, Node itself forms that binding from `module.exports`. With CommonJS output, the `__importDefault` helper does it.
```

## Practice

```task
id: ei-default-import-cjs
title: Default-import a CommonJS module
goal: |
  Work in `~/lab/module-resolution/legacy`. Make an ESM project, with a `package.json` that has `"type": "module"` and a `tsconfig.json` that uses `nodenext`. Then build a CommonJS package by hand in `node_modules/money` with these files:

  - A `package.json` with `"main": "index.js"` and `"types": "index.d.ts"`, and no `exports` or `"type"` field.
  - An `index.js` that holds `module.exports = function format(n) { return "$" + n }`.
  - An `index.d.ts` that holds `declare function format(n: number): string` and then `export = format`.

  Then write a `main.ts` that default-imports it, as `import format from "money"`, and prints `format(42)`.

  One check runs `tsc && echo clean`, which must print `clean`. Another runs `tsx main.ts`, which must print exactly:

  ```
  $42
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/legacy/node_modules/money
hints:
  - 'The package declares its single export with `export = format`.'
  - 'Default-import it with `import format from "money"`, which interop makes work.'
  - 'Run it with `tsx main.ts`.'
checks:
  - name: The default import type-checks
    run: 'cd /home/learner/lab/module-resolution/legacy && tsc && echo clean'
    expect: clean
  - name: It resolves and runs
    run: cd /home/learner/lab/module-resolution/legacy && tsx main.ts
    expect: '$42'
solution: |
  cd ~/lab/module-resolution/legacy
  cat > package.json <<'EOF'
  { "name": "legacy-task", "type": "module" }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "noEmit": true
    }
  }
  EOF
  cat > node_modules/money/package.json <<'EOF'
  { "name": "money", "version": "1.0.0", "main": "index.js", "types": "index.d.ts" }
  EOF
  cat > node_modules/money/index.js <<'EOF'
  module.exports = function format(n) { return "$" + n }
  EOF
  cat > node_modules/money/index.d.ts <<'EOF'
  declare function format(n: number): string
  export = format
  EOF
  cat > main.ts <<'EOF'
  import format from "money"
  console.log(format(42))
  EOF
  tsc && tsx main.ts
```

```task
id: ei-removed-option
title: Prove esModuleInterop is gone
goal: |
  Work in `~/lab/module-resolution/legacy`, which still holds the project from the last task. Add `"esModuleInterop": false` to the `compilerOptions`, and confirm that `tsc` now reports `TS5108`, because the option has been removed. Then take the line back out, and confirm that `tsc` is clean again.

  One check writes the config with the option and looks for `TS5108` in the output of `tsc`. Another writes it without the option and runs `tsc && echo clean`, which must print exactly:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/legacy
hints:
  - 'The error comes from the `tsconfig.json`, not from any source file.'
  - 'Search the first run for `TS5108` with `grep`.'
  - 'Removing the line restores a clean compile.'
checks:
  - name: Setting the removed option raises TS5108
    run: |
      cd /home/learner/lab/module-resolution/legacy
      cat > tsconfig.json <<'EOF'
      {
        "compilerOptions": {
          "module": "nodenext",
          "moduleResolution": "nodenext",
          "esModuleInterop": false,
          "noEmit": true
        }
      }
      EOF
      tsc 2>&1 | grep -q TS5108 && echo ok
    expect: ok
  - name: Removing it compiles cleanly
    run: |
      cd /home/learner/lab/module-resolution/legacy
      cat > tsconfig.json <<'EOF'
      {
        "compilerOptions": {
          "module": "nodenext",
          "moduleResolution": "nodenext",
          "noEmit": true
        }
      }
      EOF
      tsc && echo clean
    expect: clean
solution: |
  cd ~/lab/module-resolution/legacy
  # add the removed option -> TS5108
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "esModuleInterop": false,
      "noEmit": true
    }
  }
  EOF
  tsc || true
  # take it back out -> clean
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "noEmit": true
    }
  }
  EOF
  tsc && echo clean
```
