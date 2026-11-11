---
id: esm-and-commonjs-interop
title: "ESM and CommonJS interop"
summary: "Half the packages you depend on are CommonJS and half are ES modules, and your TypeScript has to import cleanly from both — that bridge is *interop*, and in TypeScript 7 it is no longer optional. This lesson meets the `TS5108` error that proves `esModuleInterop` can never be turned off again, default-imports a real CommonJS `export =` module to see what the always-on interop actually buys you, and revisits the old `import = require` escape hatch and the `TS1202` that fires when it meets an ES-module output."
minutes: 27
objectives:
  - "Explain what `esModuleInterop` does and why TypeScript 7 made it permanent"
  - "Recognize `TS5108` for `esModuleInterop: false` and remove the dead option"
  - "Default-import a CommonJS `export =` module and see it type-check and run"
  - "Understand the `import = require` syntax and the `TS1202` it raises against ESM output"
  - "Choose a normal ESM import over the legacy escape hatch in new code"
sources:
  - title: "TypeScript: esModuleInterop"
    url: https://www.typescriptlang.org/tsconfig/#esModuleInterop
  - title: "TypeScript Handbook: Modules reference — interop constraints"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#interoperability-rules
  - title: "Node.js: Modules — interoperability between CommonJS and ES modules"
    url: https://nodejs.org/api/esm.html#interoperability-with-commonjs
resources:
  - title: "TypeScript Handbook: Modules theory — CommonJS and ESM"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
    kind: docs
    note: "The background on why the two module systems differ and what a default import means to each. Context for the `export =` and default-import story here."
  - title: "TypeScript 5.0 release notes: --verbatimModuleSyntax"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#verbatimmodulesyntax
    kind: reference
    note: "A related flag for controlling exactly how import and export statements are emitted, useful once interop is understood."
---

## Two module systems, one program

JavaScript has two module systems that do not naturally speak to each other. **CommonJS** (CJS) is the older one — `require()` to import, `module.exports =` to export — and it is still what a large share of npm ships. **ES modules** (ESM) is the standard — `import` and `export` — and it is what new code is written in. Your TypeScript sits on top of both: you write ESM, the syntax the [[modules]] module covered, and you import packages that might be either.

The friction is the default import. A CommonJS module assigns one value to `module.exports`, which has no notion of a "default export." When you write `import express from "express"` against such a module, something has to map that single `module.exports` value onto the default binding your ESM code expects. That mapping is **interop**, and the compiler option that governs it is `esModuleInterop`.

## esModuleInterop is always on now

For years `esModuleInterop` was a flag you turned on, and turning it off changed how default imports of CommonJS behaved. TypeScript 7 ends that: the interop is permanent, and the option can no longer be set to `false`. Try it and the compiler rejects the configuration itself:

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

The source file is beside the point — `export const x = 1` has no imports at all. `TS5108` comes from the `tsconfig.json`: the `false` value for a removed option is itself the error. The fix is to delete the line. With it gone (or set to `true`, which is now the only meaning), the interop you used to opt into is simply always there.

```quiz
id: ei-ts5108
question: "In TypeScript 7, what does setting `\"esModuleInterop\": false` produce?"
options:
  - text: "`TS5108` — the option has been removed and the interop is permanent"
    correct: true
  - "Nothing; it still disables interop"
  - "A runtime error when the program starts"
  - "`TS2835`, the missing-extension error"
explain: "`esModuleInterop` can no longer be turned off in TypeScript 7. The `false` value is a removed option and raises `TS5108` from the config. Interop behavior is always on."
```

## What the always-on interop buys you

To see the interop working, import a genuinely CommonJS package the ESM way. Build a tiny `legacy` package that uses `export =` in its declaration — the TypeScript way of saying "this module's single export *is* this value," the shape a `module.exports =` CommonJS module has. Then default-import it from an ES module:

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

`import greet from "legacy"` type-checks and runs, printing `hello, switchyard`. The `legacy` package exports a single function through `export =` / `module.exports =` — there is no `export default` anywhere in it — yet the default import works. That is the interop: it synthesizes a default binding from the module's single CommonJS export, so your ESM `import greet` lands on the function. Before TypeScript 7, this exact import against a `export =` module without the flag was `TS1259`, *"Module can only be default-imported using the esModuleInterop flag."* Now the flag is always on, and the error is gone.

The same interop also makes a namespace import behave: `import * as legacy from "legacy"` gives you a well-formed namespace object rather than the raw, possibly-callable `module.exports`, with the original value reachable under a synthesized `default` property. The rule of thumb is simply that default and namespace imports of CommonJS now do the sensible thing, everywhere, with no configuration.

## The old escape hatch: import = require

Before interop existed, TypeScript had its own syntax for pulling in a CommonJS module: `import x = require("...")`. You still see it, and it still has one real use — a file that must emit a literal `require()` call. But it collides with ES-module output. Ask the compiler to emit ES modules (`module: esnext`) and the statement is rejected:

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

`TS1202` is blunt about the fix: when the output is an ES module, write a real `import`. The `import = require` form only makes sense when the output is CommonJS, because it emits a `require()` call — so under the Node modes, where a `.cts` file or a CommonJS package emits real `require`, the statement is still accepted. In an ESM-emitting project it is a dead end, and since interop now makes ordinary default imports of CommonJS work, you almost never need it in new code.

```quiz
id: ei-ts1202
question: "Under `module: esnext`, why does `import util = require(\"./util\")` raise `TS1202`?"
options:
  - text: "`import = require` emits a `require()` call, which cannot appear in ES-module output — use a normal `import`"
    correct: true
  - "`require` is not a function in TypeScript"
  - "`./util` must have a `.js` extension"
  - "The module has no default export"
explain: "`import = require` is the legacy CommonJS-import syntax and emits `require()`. That is incompatible with ES-module output, so `TS1202` fires and suggests a normal `import`. The form is only valid where the emit is CommonJS."
```

```mistakes
- **Trying to set `esModuleInterop: false`.** It is a removed option in TypeScript 7 and raises `TS5108`. Delete the line; interop is permanent.
- **Reaching for `import = require` in new ESM code.** It is the legacy escape hatch and raises `TS1202` against ESM output. A normal default or namespace import now works thanks to interop.
- **Assuming a CommonJS package has a real default export.** It does not; interop *synthesizes* one from `module.exports`. That is why `import x from "cjs-pkg"` works — not because the package wrote `export default`.
- **Expecting interop to change what runs.** It shapes how the *types* line up and how the default binding is formed; the runtime behavior still follows Node's own CJS/ESM interop rules, which the modern Node modes model.
```

## Practice

```task
id: ei-default-import-cjs
title: Default-import a CommonJS module
goal: |
  Work in `~/lab/module-resolution/legacy`. Make an ESM project (`package.json` with `"type": "module"`, a `nodenext` `tsconfig.json`). Hand-build a CommonJS package `node_modules/money` with:

  - `package.json` with `"main": "index.js"` and `"types": "index.d.ts"` (no `exports`, no `"type"`).
  - `index.js`: `module.exports = function format(n) { return "$" + n }`.
  - `index.d.ts`: `declare function format(n: number): string` then `export = format`.

  Then `main.ts` default-imports it (`import format from "money"`) and prints `format(42)`. It must type-check and print:

  ```
  $42
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/legacy/node_modules/money
hints:
  - 'The package declares its single export with `export = format`.'
  - 'Default-import it: `import format from "money"` — interop makes this work.'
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
  Still in `~/lab/module-resolution/legacy`, add `"esModuleInterop": false` to the `compilerOptions`. Confirm `tsc` now reports `TS5108` — the option has been removed. Then take the line back out and confirm `tsc` is clean again.
setup: |
  mkdir -p /home/learner/lab/module-resolution/legacy
hints:
  - 'The error comes from the `tsconfig.json`, not from any source file.'
  - 'Grep the first run for `TS5108`.'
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
