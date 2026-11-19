---
id: running-6-alongside-7
title: "Running 6 alongside 7"
summary: "The native compiler is a Go binary, and its `typescript` package does not ship the classic JavaScript compiler API that tools import, so a tool that calls `ts.createProgram` or `ts.transpileModule`, such as the typed linting of typescript-eslint, cannot run against TypeScript 7. The fix is not to downgrade. You keep `typescript@7` as the compiler that you build with, and add `typescript@6` beside it for the tools that need the old API. This lesson installs both in one project with an npm alias, probes what each package exposes to Node, finds out which `tsc` the project then runs, and sorts the toolchain into the half that needs 6 and the half that does not."
minutes: 25
objectives:
  - "Explain that the `typescript@7` package exposes no classic compiler API in-process"
  - "Probe `typescript` against an aliased `typescript@6` to see which one has `createProgram`"
  - "Install `typescript@6` under an npm alias beside `typescript@7`, and call each compiler by its path"
  - "Decide which tools call the compiler API and so need the 6.x package"
sources:
  - title: "typescript-eslint: the TypeScript ESLint toolchain"
    url: https://typescript-eslint.io/
  - title: "npm: install with an alias (npm:<pkg>@<version>)"
    url: https://docs.npmjs.com/cli/v11/commands/npm-install#description
  - title: "TypeScript Compiler API (wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
resources:
  - title: "typescript-eslint: Typed Linting"
    url: https://typescript-eslint.io/getting-started/typed-linting/
    kind: docs
    note: "Why typed linting loads the TypeScript compiler API to build a program. It is the clearest example of a tool that needs the 6.x API, not the native binary."
  - title: "microsoft/typescript-go: API status"
    url: https://github.com/microsoft/typescript-go
    kind: reference
    note: "Tracks the native port, including the state of its new programmatic API. Check it to see whether a tool that you depend on can target the native compiler yet."
---

## The native compiler builds, and it exposes no classic API

Two different things go by the name "the TypeScript compiler". One is the *command* `tsc`, which you run to type-check and emit. The other is the *library*, the JavaScript module in the `typescript` npm package that a tool imports to call `ts.createProgram`, walk a syntax tree or turn a string into JavaScript with `ts.transpileModule`. For ten years, those were the same package, because `tsc` was a thin wrapper around that library. The native compiler splits them. The `tsc` of TypeScript 7 is a Go binary. It does the job of the command, and fast, but it is not a JavaScript module that your code can import and call one function at a time.

See the split directly. Make a project that depends on both versions. npm can install a package under a second name, an *alias*, written as `name@npm:package@range`, so `typescript@6` can sit beside `typescript@7` without a clash.

```console
$ mkdir -p ~/lab/alongside/demo

$ cd ~/lab/alongside/demo

$ cat > package.json <<'EOF'
{
  "name": "alongside",
  "private": true,
  "type": "module"
}
EOF

$ npm install -D typescript@7

added 2 packages, and audited 3 packages in 581ms

found 0 vulnerabilities

$ npm install -D typescript6@npm:typescript@6

added 1 package, and audited 4 packages in 576ms

found 0 vulnerabilities

$ grep typescript package.json
    "typescript": "^7.0.2",
    "typescript6": "npm:typescript@^6.0.3"
```

The first install adds two packages, `typescript` and the native binary for your platform, which npm picks as an optional dependency. The second adds one, the 6.x `typescript`, stored in `node_modules/typescript6`. The times vary from run to run. `grep` shows the two entries that npm wrote into `devDependencies`. Their names differ even though one is a version of the other. `typescript` asks for `^7.0.2`, and `typescript6` asks for `npm:typescript@^6.0.3`, which means the package `typescript` in the range `^6.0.3`.

Now import each package from Node and ask what it offers.

```console
$ cat > probe.mjs <<'EOF'
for (const name of ["typescript", "typescript6"]) {
  const ts = (await import(name)).default
  console.log(`[${name}] version: ${ts.version}`)
  console.log(`[${name}] createProgram: ${typeof ts.createProgram}`)
  console.log(`[${name}] transpileModule: ${typeof ts.transpileModule}`)
  if (typeof ts.transpileModule === "function") {
    const out = ts.transpileModule("const x: number = 1", {}).outputText
    console.log(`[${name}] transpiled: ${JSON.stringify(out.trim())}`)
  }
}
EOF

$ node probe.mjs
[typescript] version: 7.0.2
[typescript] createProgram: undefined
[typescript] transpileModule: undefined
[typescript6] version: 6.0.3
[typescript6] createProgram: function
[typescript6] transpileModule: function
[typescript6] transpiled: "\"use strict\";\nconst x = 1;"
```

The script imports each package by name, prints its version and the type of the two functions, and calls `transpileModule` when it exists. Both packages import, and both report a version, but only the 6.x one carries the API.

- `typescript` gives you `version` and nothing that a tool reaches for. Its main entry exports only `version` and `versionMajorMinor`.
- `typescript6` gives you `createProgram`, `transpileModule` and the rest of the API, and the last line proves that it works. It turned `const x: number = 1` into `const x = 1;` inside the Node process, with the `"use strict";` line that its default options add. `JSON.stringify` shows the line break as `\n`.

A tool built on that API runs against the 6.x package and finds nothing to call in the 7.x one. TypeScript 7 does publish a newer API, under subpaths such as `typescript/unstable/sync`. As the name says, it is not stable yet, and it has a different shape, with no `createProgram` or `transpileModule`, so a tool written against the classic API does not work with it unchanged.

This is why a typed linter is the usual thing that breaks. typescript-eslint builds a *program* with the compiler API, so that its rules can ask the type checker real questions, such as whether a value can be null. It checks the version of the `typescript` package that it loads, and on 7 it stops with `typescript-eslint does not support TS 7.0.` instead of linting without types. [[linting-and-formatting]] sets up this exact situation and resolves it, and [[the-compiler-api]] is a whole module on writing against the library that this lesson is talking about.

```quiz
id: alongside-why
question: "The typed linting of typescript-eslint fails after you upgrade the project to TypeScript 7. What is the underlying reason?"
options:
  - text: "The `typescript@7` package does not expose the classic compiler API in-process, because its compiler is a Go binary, and typed linting needs that API, so typescript-eslint refuses 7"
    correct: true
  - "typescript-eslint is incompatible with strict mode, because 7 turns strict mode on by default"
  - "The lint rules were removed in the upgrade, because 7 ships its own linter"
  - "ESLint cannot read a `tsconfig.json` written for 7, because the format of the file changed"
explain: "Typed linting loads the classic TypeScript compiler API, `createProgram` and the functions around it, to build a program that it can query. The main entry of the TypeScript 7 package exports `version` but none of those functions, so typescript-eslint checks the version and stops. The answer is to give that tool a 6.x `typescript`, not to abandon 7."
```

## Keep both, 7 to build and 6 for the API

The move is to keep both, as the project above does. It depends on `typescript@7` as the compiler that you build and type-check with, and on `typescript@6` under a second name for code that needs the library. `import("typescript")` resolves to the 7.x package, and `import("typescript6")` resolves to the full 6.x library, so your own scripts import the alias.

There is a catch in the commands. Both packages ship a binary called `tsc`, and the alias renames the folder, not the binary. Ask the project which `tsc` it now runs.

```console
$ readlink node_modules/.bin/tsc
../typescript6/bin/tsc

$ npx tsc --version
Version 6.0.3
```

`node_modules/.bin/tsc` is the link that `npx tsc` and the scripts in `package.json` run, and `readlink` prints where it points. The install of the alias linked `tsc` to the 6.x compiler, so the fast build that you meant to keep is gone from `npx tsc`. Rebuild `node_modules` from scratch, and the answer changes.

```console
$ rm -rf node_modules

$ npm install

added 3 packages, and audited 4 packages in 504ms

found 0 vulnerabilities

$ readlink node_modules/.bin/tsc
../typescript/bin/tsc

$ npx tsc --version
Version 7.0.2
```

`npm install` adds all three packages from the lockfile, and this time `tsc` points at the 7.x compiler. Which one wins depends on how `node_modules` was built, so in a project with both, never trust the bare name. Call each compiler by its path instead.

```console
$ node_modules/typescript/bin/tsc --version
Version 7.0.2

$ node_modules/typescript6/bin/tsc --version
Version 6.0.3
```

Each path names its package folder, so each one always runs the version that the folder holds, and a build script that uses the path cannot drift.

The lab does the same thing outside any project. `tsc` is a TypeScript 7 installed for the whole machine, and `tsc6` is a link to the `bin/tsc` of a TypeScript 6 installed in a folder of its own, so the two names never collide.

```console
$ tsc --version
Version 7.0.2

$ tsc6 --version
Version 6.0.3
```

`tsc` is your fast native build, and `tsc6` is the compatibility compiler for anything still on the old API. You are not downgrading, and you are not forking your config. You run the right compiler for each job, from one project, until every tool that you depend on can target the native one. When it can, you drop the `typescript6` entry and keep only 7.

One kind of tool needs more than the alias. typescript-eslint imports the package named `typescript`, not `typescript6`, so it needs a `typescript` that is 6 wherever it resolves. [[linting-and-formatting]] gives the linter a folder of its own with `typescript@6`, while the application builds with 7.

```quiz
id: alongside-setup
question: "You need TypeScript 7 for your build, but a tool that still calls the 6.x compiler API. What is the clean way to have both in one project?"
options:
  - text: "Keep `typescript@7` as the build compiler and add `typescript@6` beside it, because an npm alias, or a separate folder for a tool that imports `typescript` by name, lets each one resolve the version that it supports"
    correct: true
  - "Downgrade the whole project to TypeScript 6 until the tool catches up, because two versions cannot coexist"
  - "Install `typescript@7` twice under two different names, because the second copy exposes the API"
  - "Copy the 6.x `tsc` binary into the project by hand, because npm cannot install two versions of one package"
explain: "npm aliases let two versions of the same package coexist under different names. `typescript` stays 7 for the build, and `typescript6` is 6 for code that needs the API. A tool that imports `typescript` by name gets its own folder with 6. You remove the extra 6.x install once the tool targets the native compiler."
```

```mistakes
- **Downgrading the whole project to 6 because one tool needs it.** You lose the speed of the native compiler for the sake of a linter. Add a second `typescript@6` for that tool, and keep building on 7.
- **Expecting `import("typescript")` to give you `createProgram` on 7.** It will not, because the native package exposes `version`, not the API. If your own code calls the library, import the 6.x alias.
- **Trusting `npx tsc` in a project that has both.** Both packages ship a `tsc` binary, and the last install decides which one `node_modules/.bin/tsc` runs. Call `node_modules/typescript/bin/tsc` or `node_modules/typescript6/bin/tsc` by path.
- **Assuming that every tool needs the old API.** Most do not. Biome and esbuild do their own parsing and never touch the TypeScript library, so they are unaffected. Only tools that ask the type checker questions, such as typed linting and some code generators, need the 6.x package.
- **Leaving the `typescript6` alias in forever.** It is a bridge for tools that have not caught up. Check them again at each upgrade, and drop the alias the moment that the tool supports the native compiler, so that you are not shipping two copies of TypeScript for no reason.
```

## Practice

```task
id: alongside-two-compilers
title: Build with 7, type-check a snippet with 6
goal: |
  Work in `~/lab/alongside/pair`, and confirm that both compilers are available. Write a script, `versions.sh`, that prints the major version of the default `tsc` and of `tsc6`, one per line, as `build=7` and `api=6`.

  The check runs `sh versions.sh`, which must print exactly:

  ```
  build=7
  api=6
  ```
folder: /home/learner/lab/alongside/pair
setup: |
  mkdir -p /home/learner/lab/alongside/pair
hints:
  - '`tsc --version` prints `Version 7.0.2`, and `tsc6 --version` prints `Version 6.0.3`.'
  - 'Take the major version with a command such as `tsc --version | sed "s/Version //; s/\..*//"`.'
  - 'Print `build=` with the first major and `api=` with the second.'
checks:
  - name: The script reports 7 for the build compiler and 6 for the API compiler
    run: cd /home/learner/lab/alongside/pair && sh versions.sh
    expect: |
      build=7
      api=6
solution: |
  cd ~/lab/alongside/pair
  cat > versions.sh <<'EOF'
  echo "build=$(tsc --version | sed 's/Version //; s/\..*//')"
  echo "api=$(tsc6 --version | sed 's/Version //; s/\..*//')"
  EOF
  sh versions.sh
```

```task
id: alongside-emit-with-6
title: Use the 6.x compiler as the compatibility build
goal: |
  Work in `~/lab/alongside/compat`, where `old.ts` must be emitted by the 6.x compiler, which stands in for a tool that still needs it. Use `tsc6` to compile `old.ts` to JavaScript with `--module esnext --target es2022`, and confirm that the emitted `old.js` exists and contains the function.

  The check emits with `tsc6`, looks for `function discount` in `old.js` and must print exactly:

  ```
  emitted
  ```
folder: /home/learner/lab/alongside/compat
setup: |
  mkdir -p /home/learner/lab/alongside/compat
  cat > /home/learner/lab/alongside/compat/old.ts <<'EOF'
  export function discount(price: number, pct: number): number {
    return price - price * (pct / 100)
  }
  EOF
hints:
  - 'Invoke the 6.x compiler by name: `tsc6`.'
  - 'Pass the file and the options, as in `tsc6 old.ts --module esnext --target es2022`.'
  - 'The emitted `old.js` should contain `export function discount`.'
checks:
  - name: tsc6 emits old.js with the function
    run: cd /home/learner/lab/alongside/compat && tsc6 old.ts --module esnext --target es2022 && grep -q 'function discount' old.js && echo emitted
    expect: emitted
solution: |
  cd ~/lab/alongside/compat
  tsc6 old.ts --module esnext --target es2022
  grep -q 'function discount' old.js && echo emitted
```
