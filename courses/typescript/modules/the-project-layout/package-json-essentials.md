---
id: package-json-essentials
title: "package.json essentials"
summary: "Every package is a folder with a `package.json` at its root, and a handful of its fields decide how the package is treated. `name` and `version` identify it, and `type` sets whether a plain `.js` file is an ES module or CommonJS. `main`, `module` and `types` name the entry points that Node, bundlers and the compiler load. This lesson writes a real manifest and watches `node` follow `type` to the letter, fall back to the syntax when `type` is missing and let `.mjs` and `.cjs` override it. It ends with the `bin` and `files` fields that you will use next."
minutes: 24
objectives:
  - "Identify a package by its `name` and `version`"
  - "Set `type` and know how it decides ES module versus CommonJS for a `.js` file"
  - "Use `.mjs` and `.cjs` to force a module system, whatever `type` says"
  - "Name the entry points with `main`, `module` and `types`"
  - "Recognize the `bin` and `files` fields and what they do"
sources:
  - title: "npm Docs: package.json"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
  - title: "Node.js: Packages"
    url: https://nodejs.org/api/packages.html
  - title: "TypeScript Handbook: Modules Theory"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
resources:
  - title: "Node.js: Determining Module System"
    url: https://nodejs.org/api/packages.html#determining-module-system
    kind: docs
    note: "The rules that Node uses to decide whether a file is an ES module or CommonJS. They cover the `type` field, the `.mjs` and `.cjs` extensions, the lookup of the nearest parent `package.json` and the fallback to the syntax."
  - title: "npm Docs: package.json Name and Version"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#name
    kind: reference
    note: "The naming rules, such as lowercase letters, URL-safe characters and the scope syntax, and why `version` must be valid semver for a package that you publish."
---

## A package is a folder with a manifest

A package is a folder with a `package.json` file at its root. That file is the manifest. It names the package, gives its version, declares how its code is loaded and points at the files that importing code should get. Tools such as `node`, `npm`, `tsc` and every bundler read it, and everything else follows from what it says.

A small manifest needs only a few fields:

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

`cat` prints the file back with its four fields. `name` is the identity of the package on the registry. It is lowercase and URL-safe, and it can carry a scope, such as `@acme/greeter`. `version` is a semver string of three numbers, `major.minor.patch`, that tools compare when they resolve a dependency range. For a package that you only use locally, these two can be almost anything. Once you publish, `name` must be unique on npm, and `version` must be valid semver. The next sections cover `type` and `main`.

## type decides the module system

The `type` field has the most reach. It tells Node how to read every `.js` file in the package. `"module"` makes each `.js` an *ES module*, with `import` and `export`, and `"commonjs"` makes each `.js` a *CommonJS* module, with `require` and `module.exports`. With no `type` field, Node starts from CommonJS, the historical default, and a later example shows what it does next.

Watch Node follow the field. Here `index.js` uses ES module syntax, and the manifest above sets `"type": "module"`, so it runs and prints the greeting:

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

Now change only the `type` in the manifest, and the same `index.js` stops working:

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
(Use `node --trace-warnings ...` to show where the warning was created)
/home/learner/lab/the-project-layout/cjs-pkg/index.js:1
export function hello(name) {
^^^^^^

SyntaxError: Unexpected token 'export'
    at wrapSafe (node:internal/modules/cjs/loader:1861:18)
    at Module._compile (node:internal/modules/cjs/loader:1903:20)
    at Object..js (node:internal/modules/cjs/loader:2060:10)
    at Module.load (node:internal/modules/cjs/loader:1651:32)
    at Module._load (node:internal/modules/cjs/loader:1443:12)
    at wrapModuleLoad (node:internal/modules/cjs/loader:261:19)
    at Module.executeUserEntryPoint [as runMain] (node:internal/modules/run_main:154:5)
    at node:internal/main/run_main_module:33:47

Node.js v24.22.2
```

The file is identical, and only `type` changed. Under `"commonjs"`, Node loads `index.js` as CommonJS. The first two lines are a warning that the file looks like an ES module, and they already name the fix, `"type": "module"` or the `.mjs` extension. The number in `(node:60718)` is the process ID, so yours will differ. Next come the file and line where parsing stopped, the source line and carets under `export`, which is not CommonJS syntax. Then comes `SyntaxError: Unexpected token 'export'`. The `at` lines are the stack inside the CommonJS loader of Node, and the last line names the Node version. This is the most common reason that a file will not run in a new project, and the answer is the `type` field in the nearest parent `package.json`.

Now leave `type` out entirely. Node 22 and later do not give up here:

```console runnable
$ cd ~/lab/the-project-layout

$ mkdir -p typeless

$ cd typeless

$ cat > package.json <<'EOF'
{
  "name": "greeter",
  "version": "1.0.0"
}
EOF

$ cp ../cjs-pkg/index.js .

$ node index.js
(node:60720) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/the-project-layout/typeless/index.js is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/the-project-layout/typeless/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
Hello, Ada
```

Node tried CommonJS first, found that the file does not parse as CommonJS and parsed it again as an ES module, so `Hello, Ada` still prints on the last line. The warning above it names the cost, a second parse on every run, and the fix, adding `"type": "module"` to that `package.json`. With no `package.json` at all, Node does the same fallback without the warning. A package that uses `import` should still say `"type": "module"`, so that Node never has to guess.

```quiz
id: pje-type-default
question: "A `package.json` has no `type` field, and a `.js` file in that package uses `export`. What does Node 24 do?"
options:
  - text: "It runs the file as an ES module and warns, because the file does not parse as CommonJS"
    correct: true
  - "It throws `SyntaxError`, because a missing `type` means CommonJS"
  - "It refuses to start, because every package must set `type`"
  - "It runs the file as CommonJS, because Node ignores the `export`"
explain: "With no `type`, Node starts from CommonJS. When the file fails to parse as CommonJS because of `import` or `export`, Node reparses it as an ES module and prints a `MODULE_TYPELESS_PACKAGE_JSON` warning. Only an explicit `\"type\": \"commonjs\"` turns the same file into `SyntaxError: Unexpected token 'export'`."
```

## .mjs and .cjs override the type

The `type` field is the default for `.js`, but two extensions ignore it. A `.mjs` file is always an ES module, and a `.cjs` file is always CommonJS, whatever `type` says. That is how you mix the two systems in one package. You add an ES module to a CommonJS package by naming it `.mjs`.

The `cjs-pkg` folder above has `"type": "commonjs"`, yet a `.mjs` file in it runs as an ES module:

```console runnable
$ cat > tool.mjs <<'EOF'
export const tag = "esm"

console.log(`I am ${tag}, even here`)
EOF

$ node tool.mjs
I am esm, even here
```

Node saw the `.mjs` extension and treated the file as an ES module in spite of `"type": "commonjs"`, so the `export` was legal. The rule is that the extension wins when it is `.mjs` or `.cjs`, and a plain `.js` falls back to the nearest `type`.

## The entry points

The entry point fields say which file you get when you import a package by name. There are three classic ones:

- `main` is the entry point that Node loads for `require("your-package")` or `import "your-package"`. The default is `index.js`.
- `module` is a convention that bundlers follow to pick an ES module build when one exists. Node itself does not read it.
- `types` is the declaration file, the `.d.ts`, that the TypeScript compiler loads for your package. Without it, the compiler looks only for a `.d.ts` beside the `main` file, so declarations kept anywhere else are invisible to the projects that install the package.

```console
{
  "name": "greeter",
  "version": "1.0.0",
  "type": "module",
  "main": "dist/index.js",
  "types": "dist/index.d.ts"
}
```

Code that writes `import { hello } from "greeter"` gets `dist/index.js` at runtime, from `main`, and `dist/index.d.ts` at type-check time, from `types`. The modern replacement for these fields is the `exports` map, which can send different conditions to different files. The next lesson covers it, and the `types` field gets a lesson of its own after that. For a small package, `main` and `types` are enough.

```quiz
id: pje-types-field
question: "Your published package ships a correct `.d.ts`, but projects that install it get no types. Which field most likely needs to point at the declaration file?"
options:
  - text: "`types`, or a `types` condition in `exports`, because it names the `.d.ts` that the compiler loads"
    correct: true
  - "`main`, because the compiler reads types from the runtime entry point"
  - "`module`, because the compiler reads types from the ES module build"
  - "`version`, because types resolve by version number"
explain: "`main` is the runtime entry, and `module` is a hint for bundlers. The compiler finds the declarations of a package through the `types` field, or a `types` condition in `exports`. Without either, it looks only for a `.d.ts` beside the `main` file, so a `.d.ts` shipped anywhere else is invisible, and the import has no types."
```

## bin and files

Two more fields complete a typical manifest. `bin` maps a command name to a script, so installing the package puts an executable in `node_modules/.bin`, or on the `PATH` for a global install. This is how a CLI tool ships. `files` is an allow list of what goes into the published tarball. Anything not listed is left out, except the files that npm always includes, such as `package.json` and the readme.

```console
{
  "name": "slugkit",
  "version": "1.0.0",
  "bin": { "slugify": "dist/cli.js" },
  "files": ["dist"]
}
```

Here `slugify` becomes a command that you can run after install, and only the `dist` folder is published. The `src` folder, the tests and the config stay out of what people download. The `files` field and the split between `src` and `dist` get their own lesson later in this module, and [[a-cli-tool]] covers wiring a `bin` into a real command-line tool at the end of the course.

```mistakes
- **Using `import` or `export` in a `.js` file under `"type": "commonjs"`.** Node parses it as CommonJS and throws `SyntaxError: Unexpected token 'export'`. Set `"type": "module"`, or rename the file `.mjs`.
- **Leaving `type` out of a package that uses `import`.** Node still runs the files, but only after a failed CommonJS parse, and it prints a `MODULE_TYPELESS_PACKAGE_JSON` warning every time. Set `"type": "module"`.
- **Pointing `main` at a `.ts` file.** Node refuses to strip types from files under `node_modules` and fails with `ERR_UNSUPPORTED_NODE_MODULES_TYPE_STRIPPING`, so `main` must name the built `.js`. The compiler reads types from `types`, not `main`.
- **Forgetting `types`, so the package has no types.** A `.d.ts` that the manifest never points at, and that does not sit beside `main`, is invisible to `tsc`.
- **Publishing everything.** Without a `files` allow list or an `.npmignore`, your `src` folder, tests and scratch files go to the registry too.
```

## Practice

```task
id: pje-manifest
title: Write a manifest that runs as an ES module
goal: |
  Work in `~/lab/the-project-layout/pkg`. Create a `package.json` for a package named `counter` at version `1.0.0` that makes a plain `.js` file an ES module. Then create `index.js` with at least one `export` that prints a line, and run it with `node`.

  One check looks for `"type": "module"` in `package.json`. Another reads the name and version from it, which must be `counter 1.0.0`. A third runs `node index.js`, which must print exactly:

  ```
  counting
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/pkg
hints:
  - 'The field that makes a `.js` file an ES module is `"type": "module"`.'
  - 'Without that field, Node tries CommonJS first and reparses the file as an ES module with a warning.'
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
  Work in `~/lab/the-project-layout/cjs-host`. Make a package `cjs-host` whose `package.json` sets `"type": "commonjs"`. Add a file `run.mjs` that uses `export` and prints a line. That proves that a `.mjs` file is an ES module even in a CommonJS package.

  One check looks for `"type": "commonjs"` in `package.json`. Another runs `node run.mjs`, which must print exactly:

  ```
  mjs wins
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/cjs-host
hints:
  - 'Set `"type": "commonjs"` in the manifest.'
  - 'A `.mjs` extension is always an ES module, whatever `type` says.'
  - 'A `.js` file here would fail on `export`, and the `.mjs` file does not.'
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
