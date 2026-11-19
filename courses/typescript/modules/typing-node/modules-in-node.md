---
id: modules-in-node
title: "Modules in Node"
summary: "Node has two module systems, the modern ES modules and the original CommonJS. Which one a file uses is decided by its extension or by the `type` field of the nearest `package.json`, not by how you write the imports. This lesson pins the rule down with the `.mts` and `.cts` extensions, which leave no doubt, and shows the warning that Node prints when a plain `.ts` leaves the choice open. It explains the `node:` prefix that marks a built-in module and contrasts the ESM `import.meta.url` with the CommonJS `__dirname`."
minutes: 25
objectives:
  - "Name the two module systems of Node and what decides which one a file uses"
  - "Use `.mts` for ESM and `.cts` for CommonJS without ambiguity"
  - "Set `\"type\": \"module\"` to make plain `.ts` files ES modules"
  - "Import built-in modules with the `node:` prefix"
  - "Reach the path of the current file with `import.meta.url` or `__dirname`"
sources:
  - title: "Node.js: Determining Module System"
    url: https://nodejs.org/api/packages.html#determining-module-system
  - title: "Node.js: ECMAScript Modules"
    url: https://nodejs.org/api/esm.html
  - title: "Node.js: Core Modules and the node: Prefix"
    url: https://nodejs.org/api/modules.html#core-modules
resources:
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: docs
    note: "How the compiler models ESM and CommonJS, the `.mts` and `.cts` outputs and the interop between them. It is the compiler side of the runtime rules of Node."
  - title: "MDN: import.meta"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/import.meta
    kind: reference
    note: "The `import.meta` object that ES modules have, including `import.meta.url`. CommonJS does not have it and offers `__dirname` and `__filename` instead."
---

## Two module systems, one runtime

Node is older than ES modules. Its original system is *CommonJS*, which imports with `require()`, exports with `module.exports` and loads synchronously. When the language gained its own module system, *ES modules*, with `import`, `export` and asynchronous loading, Node adopted it beside CommonJS rather than replacing it. Both still run today, and a single project can contain files of each. [[modules]] covers the `import` and `export` syntax. What matters here is the rule that Node uses to decide which system a given file is.

That rule is mostly about the file, not its contents. Node decides first from the extension or from the `type` field of `package.json`, and then expects the matching syntax. Only when neither one settles it does Node look at the syntax, and then it warns, as a later section shows.

## The extension can settle it outright

Two extensions remove all doubt. A `.mts` file is always an ES module, and a `.cts` file is always CommonJS, whatever any `package.json` says. Start with `.mts`:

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

It ran as an ES module with `import` and `import.meta.url`, with no configuration. The `basename` of the URL is the file name, `greet.mts`, and the protocol of the URL is `file:`. Now the CommonJS twin, `.cts`:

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

The `.cts` file used `require`, and `typeof __dirname` is `string`, because CommonJS gives every file its own `require` and `__dirname`. `path.join` joined the parts into `a/b/c.txt`. The extension alone decided the system. When a file must be one system or the other, such as a config file or a script, use `.mts` or `.cts`.

```quiz
id: mn-extensions
question: "What module system does a `.cts` file use?"
options:
  - text: "CommonJS, because the `.cts` extension forces it whatever `package.json` says"
    correct: true
  - "ES modules, because TypeScript defaults to ESM"
  - "Whatever `type` says, because the nearest `package.json` decides"
  - "It depends on the syntax, because Node reads `require` or `import`"
explain: "`.cts` is always CommonJS and `.mts` is always an ES module, whatever any `package.json` says. The plain `.ts` extension is the one that defers to the `type` field."
```

## A plain .ts defers to package.json

A plain `.ts` file has no built-in answer, so Node reads the nearest `package.json` and its `type` field. If `type` is missing, Node has to guess, and it tells you so:

```console
$ cat > loose.ts <<'EOF'
import { basename } from "node:path"
console.log(basename(import.meta.url))
EOF

$ node loose.ts
(node:1234) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/typing-node/modules/loose.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
loose.ts
```

The code still ran and printed `loose.ts` on the last line. The four lines before it are a warning on stderr. The number after `node:` is the process ID, which changes on every run. The nearest `package.json` is the empty `~/lab/package.json` that the lab keeps, and it has no `type`. So Node tried CommonJS, hit the `import`, reparsed the file as an ES module and warned that this costs time. The warning names that file as the place to add `"type": "module"`, and its last line says how to get a stack trace for the warning. Rather than change the shared file of the lab, make the choice explicit with a `package.json` in this folder:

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

`node clean.ts` prints `file: clean.ts` with no warning. With `"type": "module"`, every plain `.ts` or `.js` file in this folder is an ES module, and so is every file in the folders below it that have no `package.json` of their own. Set `"type": "commonjs"` instead, and they are all CommonJS. This one field is how most projects declare their default, and the `.mts` and `.cts` extensions are for the exceptions.

## The node: prefix names a built-in

You have seen `"node:path"` rather than `"path"` in every import above. The `node:` prefix marks the import as a module built into Node. Without it, `import ... from "path"` still loads the built-in, because Node checks its own modules before any package, so even an installed package named `path` cannot take its place. The prefix is still the form to prefer, for two reasons. A reader sees at once that the import is a built-in and not a package from npm. And some newer built-ins, such as `node:test`, exist only with the prefix, so `require("test")` fails with `Cannot find module 'test'`:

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

The script prints its three lines, so both `node:fs/promises` and `node:path` resolved to the built-ins. TypeScript types them from `@types/node` the same way whether or not you write the prefix.

```quiz
id: mn-node-prefix
question: "Why prefer `import { join } from \"node:path\"` over `from \"path\"`?"
options:
  - text: "Clarity, because the prefix marks a built-in, and some built-ins exist only with it"
    correct: true
  - "Safety, because an installed package named `path` would replace a bare `\"path\"`"
  - "Speed, because the prefix makes the import run faster"
  - "Types, because only `node:` imports get types from `@types/node`"
explain: "Node loads its own modules before any package, so a bare `\"path\"` is still the built-in. The prefix makes that plain to a reader, and modules such as `node:test` exist only with it. Both forms get the same types from `@types/node`."
```

## Finding the current file

The two systems expose the location of the current file differently. An ES module has `import.meta.url`, a `file:` URL string that you convert to a path when you need one. CommonJS has `__dirname` and `__filename`, plain path strings that are always present. You saw both above, when `greet.mts` read `import.meta.url` and `greet.cts` had `__dirname`. If you need a directory path in an ES module, convert the URL:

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

It prints `true`, because the folder is `modules`. `fileURLToPath` turns the `file:` URL into an ordinary path, and `dirname` takes its directory. That is the ESM way to get what `__dirname` gives you directly in CommonJS. Node 20.11 and later also put the same two paths on `import.meta`, as `import.meta.dirname` and `import.meta.filename`, and `@types/node` types them, so in current Node you can skip the conversion. New code is almost always ESM, so `import.meta` is the one to use, and `__dirname` is what you meet in older CommonJS code.

```mistakes
- **Thinking that `import` syntax makes a file an ES module.** Node decides from the extension or the `type` field of `package.json` first. A plain `.ts` with no `type` field makes Node guess and warn.
- **Leaving `type` out of `package.json`.** You get the `MODULE_TYPELESS_PACKAGE_JSON` warning and a slower reparse. Set `"type": "module"` or `"type": "commonjs"` explicitly.
- **Reaching for `__dirname` in an ES module.** It does not exist there. Use `import.meta.dirname`, or `import.meta.url` with `fileURLToPath`, instead.
- **Writing bare `"fs"` or `"path"`.** It still loads the built-in, but a reader cannot tell it from a package, and newer built-ins such as `node:test` need the prefix. Prefer the `node:` prefix for built-ins.
```

## Practice

```task
id: mn-esm-cjs
title: One module each way
goal: |
  Work in `~/lab/typing-node/modules-practice`. Write two files that print the same style of line:

  - `esm.mts`, an ES module that imports `basename` from `node:path` and prints `kind: esm`
  - `cjs.cts`, a CommonJS module that loads `node:path` with `require` and prints `kind: cjs`

  Each file prints only its one line. The extensions force the module system, so no `package.json` is needed.

  One check runs `node esm.mts`, which must print exactly `kind: esm`. Another runs `node cjs.cts`, which must print exactly `kind: cjs`.
setup: |
  mkdir -p /home/learner/lab/typing-node/modules-practice
hints:
  - 'In `.mts`, use `import { basename } from "node:path"`. In `.cts`, use `const { basename } = require("node:path")`.'
  - 'Use the import somewhere, such as in `typeof basename`, so that the import is kept and the file loads the module.'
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
  Work in `~/lab/typing-node/modules-practice`. Write `where.mts` that computes its own directory from `import.meta.url`, with `fileURLToPath` from `node:url` and `dirname` from `node:path`. It prints whether that directory path ends with `modules-practice`.

  One check runs `node where.mts`, which must print exactly:

  ```
  in modules-practice: true
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/modules-practice
hints:
  - 'Convert the URL with `fileURLToPath(import.meta.url)`, and then take the `dirname` of that.'
  - '`__dirname` does not exist in an ES module, and this is the ESM replacement.'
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
