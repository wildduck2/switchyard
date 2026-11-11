---
id: package-json-essentials
title: "package.json essentials"
summary: "Every package is a folder with a `package.json` at its root, and a handful of its fields decide how the whole thing is treated: `name` and `version` identify it, `type` sets whether a bare `.js` file is an ES module or CommonJS, and `main`/`module`/`types` name the entry points a consumer and the compiler load. This lesson writes a real manifest, watches `node` honour `type` to the letter, sees `.mjs` and `.cjs` override it, and names the `bin` and `files` fields you will reach for next."
minutes: 24
objectives:
  - "Identify a package by its `name` and `version`"
  - "Set `type` and know how it decides ES module versus CommonJS for a `.js` file"
  - "Use `.mjs` and `.cjs` to force a module system regardless of `type`"
  - "Name the entry points with `main`, `module` and `types`"
  - "Recognize the `bin` and `files` fields and what they do"
sources:
  - title: "npm docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
  - title: "Node.js: Modules — Packages"
    url: https://nodejs.org/api/packages.html
  - title: "TypeScript Handbook: Modules — theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
resources:
  - title: "Node.js: Determining module system"
    url: https://nodejs.org/api/packages.html#determining-module-system
    kind: docs
    note: "The exact rules Node uses to decide whether a file is an ES module or CommonJS — the `type` field, the `.mjs`/`.cjs` extensions, and the nearest-parent lookup this lesson demonstrates."
  - title: "npm docs: package.json name and version"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#name
    kind: reference
    note: "The naming rules — lowercase, URL-safe, scope syntax — and why `version` must be valid semver for a package you intend to publish."
---

## A package is a folder with a manifest

A package is nothing more than a folder with a `package.json` file at its root. That file is the manifest: it names the package, says what version it is, declares how its code is loaded, and points at the files a consumer should reach for. Tools read it — `node`, `npm`, `tsc`, every bundler — and everything downstream follows from what it says.

The smallest useful manifest is two lines of real content:

```console runnable
$ mkdir -p ~/lab/the-project-layout/greeter

$ cd ~/lab/the-project-layout/greeter

$ cat > package.json <<'EOF'
{
  "name": "greeter",
  "version": "1.0.0",
  "type": "module",
  "main": "index.js"
}
EOF

$ cat package.json
{
  "name": "greeter",
  "version": "1.0.0",
  "type": "module",
  "main": "index.js"
}
```

`name` is the package's identity on the registry — lowercase, URL-safe, optionally scoped like `@acme/greeter`. `version` is a semver string, three numbers `major.minor.patch`, that tooling compares when it resolves a dependency range. For a package you only ever use locally these two can be almost anything, but the moment you publish, `name` must be unique on npm and `version` must be valid semver.

## type decides the module system

The `type` field is the one with the most reach. It tells Node how to interpret every `.js` file in the package: `"module"` means each `.js` is an **ES module** (`import`/`export`), and `"commonjs"` means each `.js` is a **CommonJS** module (`require`/`module.exports`). If the field is absent, Node defaults to `"commonjs"` — the historical default — so a modern package that uses `import` must say `"type": "module"` explicitly.

Watch Node honour it. Here `index.js` uses ES module syntax, and the manifest above sets `"type": "module"`, so it runs:

```console runnable
$ cat > index.js <<'EOF'
export function hello(name) {
  return `Hello, ${name}`
}

console.log(hello("Ada"))
EOF

$ node index.js
Hello, Ada
```

Now change nothing but the manifest's `type`, and the *same* `index.js` stops working:

```console runnable
$ cd ~/lab/the-project-layout

$ mkdir -p cjs-pkg

$ cd cjs-pkg

$ cat > package.json <<'EOF'
{
  "name": "greeter",
  "version": "1.0.0",
  "type": "commonjs",
  "main": "index.js"
}
EOF

$ cat > index.js <<'EOF'
export function hello(name) {
  return `Hello, ${name}`
}

console.log(hello("Ada"))
EOF

$ node index.js
```
```text
(node:60718) Warning: Failed to load the ES module: /home/learner/lab/the-project-layout/cjs-pkg/index.js. Make sure to set "type": "module" in the nearest package.json file or use the .mjs extension.
...
SyntaxError: Unexpected token 'export'
    at wrapSafe (node:internal/modules/cjs/loader:1762:18)
```

The file is byte-for-byte identical; only `type` changed. Under `"commonjs"`, Node parses `index.js` as CommonJS, hits the `export` keyword — which is not CommonJS — and throws `SyntaxError: Unexpected token 'export'`. The warning even tells you the fix: set `"type": "module"`, or use the `.mjs` extension. This is the single most common "why won't my file run" in a new project, and the answer is always the `type` field in the **nearest** parent `package.json`.

```quiz
id: pje-type-default
question: "A package.json has no `type` field. How does Node interpret a `.js` file in that package?"
options:
  - text: "As CommonJS — `type` defaults to `\"commonjs\"`, so `import`/`export` in a `.js` file is a syntax error"
    correct: true
  - "As an ES module — modern Node defaults to ES modules"
  - "Node refuses to run it until `type` is set"
  - "It guesses from the file's contents"
explain: "When `type` is absent, Node treats `.js` as CommonJS — the historical default. A package that writes `import`/`export` in `.js` files must set `\"type\": \"module\"` explicitly, or Node throws `SyntaxError: Unexpected token 'export'`."
```

## .mjs and .cjs override the type

The `type` field is the default for `.js`, but two extensions are absolute and ignore it. A `.mjs` file is **always** an ES module, and a `.cjs` file is **always** CommonJS, no matter what `type` says. That is how you mix the two systems in one package: drop an ES module into an otherwise-CommonJS package by naming it `.mjs`.

The `cjs-pkg` folder above has `"type": "commonjs"`, yet a `.mjs` file in it runs as ES module:

```console runnable
$ cat > tool.mjs <<'EOF'
export const tag = "esm"

console.log(`I am ${tag}, even here`)
EOF

$ node tool.mjs
I am esm, even here
```

Node saw the `.mjs` extension, treated the file as an ES module in spite of `"type": "commonjs"`, and the `export` was legal. The rule to carry: the extension wins when it is `.mjs` or `.cjs`; a plain `.js` falls back to the nearest `type`.

## main, module and types: the entry points

The entry-point fields say *which file* a consumer gets when they import your package by name. The classic three:

- **`main`** — the entry point Node loads for `require("your-package")` or `import "your-package"`. The default is `index.js`.
- **`module`** — a convention (not read by Node itself) that bundlers honour to pick an ES-module build when one exists.
- **`types`** — the declaration file (`.d.ts`) the TypeScript compiler loads for your package. Without it, a consumer's `tsc` cannot see your types.

```console
{
  "name": "greeter",
  "version": "1.0.0",
  "type": "module",
  "main": "dist/index.js",
  "types": "dist/index.d.ts"
}
```

A consumer who writes `import { hello } from "greeter"` gets `dist/index.js` at runtime (from `main`) and `dist/index.d.ts` at type-check time (from `types`). The modern replacement for these — the `exports` map, which can route different conditions to different files — is the subject of the next lesson, and the `types` field gets a lesson of its own after it. For a small package, `main` plus `types` is enough.

```quiz
id: pje-types-field
question: "Your published package ships a correct `.d.ts`, but consumers' `tsc` cannot find your types. Which field most likely points at the declaration?"
options:
  - text: "`types` (or a `types` condition in `exports`) — it names the `.d.ts` the compiler loads"
    correct: true
  - "`main` — the compiler reads types from the runtime entry point"
  - "`module` — the compiler reads types from the ES-module build"
  - "`version` — types resolve by version number"
explain: "`main` is the runtime entry; `module` is a bundler hint. The compiler finds a package's declarations through the `types` field (or a `types` condition in `exports`). Without it, the shipped `.d.ts` is invisible and the import is untyped."
```

## bin and files

Two more fields round out a typical manifest. **`bin`** maps a command name to a script, so installing the package puts an executable on the user's `PATH` — this is how a CLI tool ships. **`files`** is an allow-list of what gets included in the published tarball; anything not listed (and not always-included, like `package.json` and the readme) is left out.

```console
{
  "name": "slugkit",
  "version": "1.0.0",
  "bin": { "slugify": "dist/cli.js" },
  "files": ["dist"]
}
```

Here `slugify` becomes a runnable command after install, and only the `dist` folder is published — the `src`, tests and config stay out of what consumers download. The `files` field and the `src`-versus-`dist` split get their own lesson later in this module, and wiring a `bin` into a real command-line tool is the finale, [[a-cli-tool]].

```mistakes
- **Using `import`/`export` in a `.js` file without `"type": "module"`.** Node parses it as CommonJS and throws `SyntaxError: Unexpected token 'export'`. Set `type`, or rename the file `.mjs`.
- **Expecting `type` to default to ES modules.** It defaults to `"commonjs"`. A modern package must opt in with `"type": "module"`.
- **Pointing `main` at a `.ts` file.** Consumers run JavaScript; `main` names the built `.js`. The compiler reads types from `types`, not `main`.
- **Forgetting `types`, so consumers get no types.** A shipped `.d.ts` the manifest never points at is invisible to `tsc`.
- **Publishing everything.** Without a `files` allow-list (or an `.npmignore`), your `src`, tests and scratch files go to the registry too.
```

## Practice

```task
id: pje-manifest
title: Write a manifest that runs as an ES module
goal: |
  Work in `~/lab/the-project-layout/pkg`. Create a `package.json` for a package named `counter`, version `1.0.0`, that makes a plain `.js` file an ES module. Then create `index.js` that `export`s nothing but prints a line, and run it with `node`.

  The output must be exactly:

  ```
  counting
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/pkg
hints:
  - 'The field that makes a `.js` file an ES module is `"type": "module"`.'
  - 'Without that field Node parses `.js` as CommonJS and an `import`/`export` is a syntax error.'
  - 'Run it with `node index.js`.'
checks:
  - name: The manifest sets the ES-module type
    run: cd /home/learner/lab/the-project-layout/pkg && grep -q '"type"[[:space:]]*:[[:space:]]*"module"' package.json && echo ok
    expect: ok
  - name: The package is named counter at version 1.0.0
    run: cd /home/learner/lab/the-project-layout/pkg && node -e "const p=require('./package.json'); console.log(p.name, p.version)"
    expect: counter 1.0.0
  - name: The file runs as an ES module
    run: cd /home/learner/lab/the-project-layout/pkg && node index.js
    expect: counting
solution: |
  mkdir -p ~/lab/the-project-layout/pkg
  cd ~/lab/the-project-layout/pkg
  cat > package.json <<'EOF'
  {
    "name": "counter",
    "version": "1.0.0",
    "type": "module",
    "main": "index.js"
  }
  EOF
  cat > index.js <<'EOF'
  export const started = true
  console.log("counting")
  EOF
  node index.js
```

```task
id: pje-mjs-override
title: Force an ES module with .mjs
goal: |
  Still in `~/lab/the-project-layout`, make a package `cjs-host` whose `package.json` sets `"type": "commonjs"`. Add a file `run.mjs` that uses `export` and prints a line — proving a `.mjs` file is an ES module even in a CommonJS package.

  Running `node run.mjs` must print exactly:

  ```
  mjs wins
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/cjs-host
hints:
  - 'Set `"type": "commonjs"` in the manifest.'
  - 'A `.mjs` extension is always an ES module, regardless of `type`.'
  - 'A `.js` file here would fail on `export`; the `.mjs` does not.'
checks:
  - name: The manifest is a CommonJS package
    run: cd /home/learner/lab/the-project-layout/cjs-host && grep -q '"type"[[:space:]]*:[[:space:]]*"commonjs"' package.json && echo ok
    expect: ok
  - name: The .mjs file runs as an ES module
    run: cd /home/learner/lab/the-project-layout/cjs-host && node run.mjs
    expect: mjs wins
solution: |
  mkdir -p ~/lab/the-project-layout/cjs-host
  cd ~/lab/the-project-layout/cjs-host
  cat > package.json <<'EOF'
  {
    "name": "cjs-host",
    "version": "1.0.0",
    "type": "commonjs"
  }
  EOF
  cat > run.mjs <<'EOF'
  export const ok = true
  console.log("mjs wins")
  EOF
  node run.mjs
```
