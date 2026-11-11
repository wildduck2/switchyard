---
id: modules-in-node
title: "Modules in Node"
summary: "Node carries two module systems — the modern ES modules and the original CommonJS — and which one a file uses is decided by its extension or the nearest `package.json` `type` field, not by how you write the imports. This lesson pins the rule down with the unambiguous `.mts` and `.cts` extensions, shows the warning Node prints when a plain `.ts` leaves the choice open, explains the `node:` prefix that names a built-in module unmistakably, and contrasts the ESM `import.meta.url` with the CommonJS `__dirname`."
minutes: 25
objectives:
  - "Name Node's two module systems and what decides which one a file uses"
  - "Use `.mts` for ESM and `.cts` for CommonJS without ambiguity"
  - "Set `\"type\": \"module\"` to make plain `.ts` files ES modules"
  - "Import built-in modules with the `node:` prefix"
  - "Reach the current file's path with `import.meta.url` or `__dirname`"
sources:
  - title: "Node.js: Determining module system"
    url: https://nodejs.org/api/packages.html#determining-module-system
  - title: "Node.js: ECMAScript modules"
    url: https://nodejs.org/api/esm.html
  - title: "Node.js: Core modules and the node: prefix"
    url: https://nodejs.org/api/modules.html#core-modules
resources:
  - title: "TypeScript handbook: Modules reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: docs
    note: "How the compiler models ESM and CommonJS, the `.mts`/`.cts` outputs, and interop between them. The compiler-side companion to Node's runtime rules."
  - title: "MDN: import.meta"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/import.meta
    kind: reference
    note: "The `import.meta` object available in ES modules, including `import.meta.url`. Not available in CommonJS, which has `__dirname` and `__filename` instead."
---

## Two module systems, one runtime

Node predates ES modules. Its original system is **CommonJS** — `require()` to import, `module.exports` to export, run synchronously. When the language gained its own module system, **ES modules** — `import`/`export`, resolved asynchronously — Node adopted it alongside CommonJS rather than replacing it. Both still run today, and a single project can contain files of each. The thing to understand is not the syntax (you already know `import`/`export` from [[modules]]) but the rule Node uses to decide which system a given file is.

That rule is about the *file*, not its contents. Writing `import` in a file does not make it an ES module; Node decides first, from the extension or configuration, and then expects the matching syntax.

## The extension can settle it outright

Two extensions remove all doubt. A **`.mts`** file is always an ES module; a **`.cts`** file is always CommonJS — regardless of any `package.json`. Start with `.mts`:

```console runnable
$ mkdir -p ~/lab/typing-node/modules

$ cd ~/lab/typing-node/modules

$ cat > greet.mts <<'EOF'
import { basename } from "node:path"
console.log("esm file:", basename(import.meta.url))
console.log("meta url scheme:", new URL(import.meta.url).protocol)
EOF

$ node greet.mts
esm file: greet.mts
meta url scheme: file:
```

It ran as an ES module, used `import`, and had `import.meta.url` — all with no configuration. Now the CommonJS twin, `.cts`:

```console runnable
$ cat > greet.cts <<'EOF'
const path = require("node:path")
console.log("dir has __dirname?", typeof __dirname)
console.log("joined:", path.join("a", "b", "c.txt"))
EOF

$ node greet.cts
dir has __dirname? string
joined: a/b/c.txt
```

The `.cts` file used `require` and had `__dirname`, the CommonJS globals. The extension alone decided the system. When you want to be unambiguous — a config file, a script that must be one or the other — reach for `.mts` or `.cts`.

```quiz
id: mn-extensions
question: "What module system does a `.cts` file use?"
options:
  - text: "CommonJS, always — the `.cts` extension forces it regardless of `package.json`"
    correct: true
  - "ES modules, because TypeScript defaults to ESM"
  - "Whichever the nearest `package.json` `type` field says"
  - "It depends on whether the file uses `require` or `import`"
explain: "`.cts` is always CommonJS and `.mts` is always an ES module, independent of any `package.json`. The plain `.ts` extension is the one that defers to the `type` field."
```

## A plain .ts defers to package.json

A plain `.ts` file has no built-in answer, so Node consults the nearest `package.json` and its `type` field. If `type` is missing, Node has to guess, and it tells you so:

```console
$ cat > loose.ts <<'EOF'
import { basename } from "node:path"
console.log(basename(import.meta.url))
EOF

$ node loose.ts
(node:1234) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/typing-node/modules/loose.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to .../package.json.
loose.ts
```

The code still ran — Node saw `import`, reparsed the file as an ES module, and warned that it had to guess. Make the choice explicit with a `package.json`:

```console runnable
$ cat > package.json <<'EOF'
{ "type": "module" }
EOF

$ cat > clean.ts <<'EOF'
import { basename } from "node:path"
console.log("file:", basename(import.meta.url))
EOF

$ node clean.ts
file: clean.ts
```

With `"type": "module"`, every plain `.ts` (and `.js`) in this directory tree is an ES module, no warning, no guessing. Set `"type": "commonjs"` instead and they are all CommonJS. This one field is how most projects declare their default; the `.mts`/`.cts` extensions are for the exceptions.

## The node: prefix names a built-in

You have seen `"node:path"` rather than `"path"` in every import above. The `node:` prefix says *this is a Node built-in module*, unmistakably. Without it, `import ... from "path"` works too, but it is ambiguous: if someone publishes a package literally named `path`, a bare `"path"` could resolve to that package instead of the built-in. The `node:` prefix can never be anything but the built-in, so it is the form to prefer:

```console runnable
$ cat > builtins.ts <<'EOF'
import { readFile } from "node:fs/promises"
import { join } from "node:path"
console.log("imported from node: builtins")
console.log("readFile is a function:", typeof readFile === "function")
console.log("join is a function:", typeof join === "function")
EOF

$ node builtins.ts
imported from node: builtins
readFile is a function: true
join is a function: true
```

Both `node:fs/promises` and `node:path` resolved to the built-ins, and TypeScript types them from `@types/node` the same way whether or not you write the prefix. Prefer `node:` — it documents intent and closes the ambiguity.

```quiz
id: mn-node-prefix
question: "Why prefer `import { join } from \"node:path\"` over `from \"path\"`?"
options:
  - text: "The `node:` prefix always resolves to the built-in and can never be shadowed by an installed package named `path`"
    correct: true
  - "`\"path\"` does not work at all in modern Node"
  - "The prefix makes the import run faster"
  - "Only `node:` imports get types from `@types/node`"
explain: "`node:path` is unambiguous — it is always the built-in. A bare `\"path\"` could in principle resolve to a third-party package of that name. Both get the same types; the prefix is about resolution safety and clear intent."
```

## Finding the current file

The two systems expose the current file's location differently. An ES module has `import.meta.url` — a `file:` URL string you convert to a path when you need one. CommonJS has `__dirname` and `__filename` — plain path strings, always present. You saw both above: `greet.mts` read `import.meta.url`; `greet.cts` had `__dirname`. If you need a directory path in an ES module, convert the URL:

```console runnable
$ cat > here.mts <<'EOF'
import { fileURLToPath } from "node:url"
import { dirname } from "node:path"
const dir = dirname(fileURLToPath(import.meta.url))
console.log("dir ends with modules:", dir.endsWith("modules"))
EOF

$ node here.mts
dir ends with modules: true
```

`fileURLToPath` turns the `file:` URL into an ordinary path, and `dirname` takes its directory — the ESM way to get what `__dirname` gives you for free in CommonJS. New code is almost always ESM, so `import.meta.url` is the one to reach for; `__dirname` is what you meet in older CommonJS code.

```mistakes
- **Thinking `import` syntax makes a file an ES module.** Node decides from the extension or `package.json` `type` first. A plain `.ts` with no `type` field makes Node guess and warn.
- **Leaving `type` out of `package.json`.** You get the `MODULE_TYPELESS_PACKAGE_JSON` warning and a slower reparse. Set `"type": "module"` (or `"commonjs"`) explicitly.
- **Reaching for `__dirname` in an ES module.** It does not exist there. Use `import.meta.url` and `fileURLToPath` instead.
- **Writing bare `\"fs\"` or `\"path\"`.** It works but is ambiguous. Prefer the `node:` prefix for built-ins.
```

## Practice

```task
id: mn-esm-cjs
title: One module each way
goal: |
  Work in `~/lab/typing-node/modules-practice`. Write two files that print the same style of line:

  - `esm.mts` — an ES module that imports `basename` from `node:path` and prints `kind: esm`.
  - `cjs.cts` — a CommonJS module that `require`s `node:path` and prints `kind: cjs`.

  Each should just print its one line. The extensions force the module system, so no `package.json` is needed.
setup: |
  mkdir -p /home/learner/lab/typing-node/modules-practice
hints:
  - 'In `.mts` use `import { basename } from "node:path"`; in `.cts` use `const { basename } = require("node:path")`.'
  - 'The import does not need to be used for the point — but reference it so the file genuinely loads the module, e.g. `typeof basename`.'
  - 'Print exactly `kind: esm` and `kind: cjs`.'
checks:
  - name: The ESM file runs and prints its kind
    run: cd /home/learner/lab/typing-node/modules-practice && node esm.mts
    expect: 'kind: esm'
  - name: The CommonJS file runs and prints its kind
    run: cd /home/learner/lab/typing-node/modules-practice && node cjs.cts
    expect: 'kind: cjs'
solution: |
  cd ~/lab/typing-node/modules-practice
  cat > esm.mts <<'EOF'
  import { basename } from "node:path"
  if (typeof basename === "function") console.log("kind: esm")
  EOF
  cat > cjs.cts <<'EOF'
  const { basename } = require("node:path")
  if (typeof basename === "function") console.log("kind: cjs")
  EOF
  node esm.mts
  node cjs.cts
```

```task
id: mn-dirname
title: Get the directory in an ES module
goal: |
  Still in `~/lab/typing-node/modules-practice`, write `where.mts` that computes its own directory from `import.meta.url` (using `fileURLToPath` from `node:url` and `dirname` from `node:path`) and prints:

  ```
  in modules-practice: true
  ```

  where the boolean is whether the directory path ends with `modules-practice`.
setup: |
  mkdir -p /home/learner/lab/typing-node/modules-practice
hints:
  - 'Convert the URL with `fileURLToPath(import.meta.url)`, then take `dirname` of that.'
  - '`__dirname` does not exist in an ES module — this is the ESM replacement.'
  - 'Print `in modules-practice:` followed by `dir.endsWith("modules-practice")`.'
checks:
  - name: It derives the directory and confirms the name
    run: cd /home/learner/lab/typing-node/modules-practice && node where.mts
    expect: 'in modules-practice: true'
solution: |
  cd ~/lab/typing-node/modules-practice
  cat > where.mts <<'EOF'
  import { fileURLToPath } from "node:url"
  import { dirname } from "node:path"
  const dir = dirname(fileURLToPath(import.meta.url))
  console.log("in modules-practice:", dir.endsWith("modules-practice"))
  EOF
  node where.mts
```
