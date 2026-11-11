---
id: running-6-alongside-7
title: "Running 6 alongside 7"
summary: "The native compiler is a Go binary, and it does not ship the JavaScript compiler API that in-process tools import — so a tool that calls `ts.createProgram` or `ts.transpileModule`, like typescript-eslint's typed linting, cannot run against TypeScript 7. The fix is not to downgrade: you keep `typescript@7` as the compiler you build with and install `typescript@6` under an alias for the tools that need the old API. This lesson probes what each package exposes to Node, sets up the `npm:typescript@6` alias and the `tsc6` command, and explains which half of your toolchain uses which."
minutes: 25
objectives:
  - "Explain that the native TS7 package exposes no in-process compiler API"
  - "Probe `typescript` vs an aliased `typescript@6` to see which has `createProgram`"
  - "Install `typescript@6` under an npm alias beside `typescript@7`"
  - "Decide which tools call the compiler API and so need the 6.x build"
sources:
  - title: "typescript-eslint: the TypeScript ESLint toolchain"
    url: https://typescript-eslint.io/
  - title: "npm: install with an alias (npm:<pkg>@<version>)"
    url: https://docs.npmjs.com/cli/v10/commands/npm-install#description
  - title: "TypeScript Compiler API (wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
resources:
  - title: "typescript-eslint: Typed Linting"
    url: https://typescript-eslint.io/getting-started/typed-linting/
    kind: docs
    note: "Why typed linting loads the TypeScript compiler API to build a program. The clearest example of a tool that needs the 6.x API, not the native binary."
  - title: "microsoft/typescript-go — API status"
    url: https://github.com/microsoft/typescript-go
    kind: reference
    note: "Tracks the native port, including the state of a programmatic API. Check it to see whether a tool you depend on can target the native compiler yet."
---

## The native compiler builds; it does not expose an API

Two different things wear the name "the TypeScript compiler". One is the **command** `tsc`, which you run to type-check and emit. The other is the **library** — the `typescript` npm package's JavaScript module, the one a tool `import`s to call `ts.createProgram`, walk an AST, or `ts.transpileModule` a string. For ten years those were the same package: `tsc` was a thin wrapper around that library. The native compiler splits them. `tsc` in TypeScript 7 is a Go binary; it does the command's job superbly and fast, but it is not a JavaScript module your code can import and call function-by-function.

See the split directly. Import each package from Node and ask what it offers:

```console
$ node probe.mjs
[typescript] version: 7.0.2
[typescript] createProgram: undefined
[typescript] transpileModule: undefined
[typescript6] version: 6.0.3
[typescript6] createProgram: function
[typescript6] transpileModule: function
[typescript6] transpiled: "\"use strict\";\nconst x = 1;"
```

Both packages import, and both report a version — but only the 6.x one carries the API. `typescript@7` gives you `version` and not the functions a tool reaches for; `typescript6` (an alias for `typescript@6`) gives you `createProgram`, `transpileModule`, the lot, and the last line proves it works — it transpiled `const x: number = 1` down to `const x = 1;` in-process. A tool built on that API runs against the 6.x package and finds nothing to call in the 7.x one.

This is why a typed linter is the usual thing that breaks. typescript-eslint builds a *program* with the compiler API so its rules can ask the type-checker real questions ("is this value possibly null?"). Point it at TypeScript 7 and it cannot find the API it needs; it refuses rather than lint half-blind. The module [[linting-and-formatting]] sets this exact situation up and resolves it, and [[the-compiler-api]] is a whole module on writing against the library this lesson is talking about.

```quiz
id: alongside-why
question: "typescript-eslint's typed linting fails after you upgrade the project to TypeScript 7, reporting that it cannot use the compiler. What is the underlying reason?"
options:
  - text: "The native `tsc` is a Go binary and the `typescript@7` package does not expose the in-process JavaScript compiler API that typed linting calls"
    correct: true
  - "typescript-eslint is incompatible with strict mode, which 7 enables by default"
  - "The lint rules themselves were removed in the 7 upgrade"
  - "ESLint cannot read `tsconfig.json` files written for TypeScript 7"
explain: "Typed linting loads the TypeScript compiler API (`createProgram` and friends) to build a program it can query. The native TypeScript 7 package exposes `version` but not those functions, so a tool built on the API has nothing to call. The answer is to give that tool a 6.x `typescript`, not to abandon 7."
```

## Keep both: 7 to build, 6 for the API

The move is to install *both*. Your project depends on `typescript@7` as the compiler you build and type-check with, and on `typescript@6` under a second name for the tools that need the library. npm's alias syntax installs a package under a name of your choosing, so the two do not collide:

```console
$ npm install -D typescript@7

$ npm install -D typescript6@npm:typescript@6
```

That writes two entries whose names differ even though one is a version of the other:

```console
$ grep typescript package.json
    "typescript": "^7.0.2",
    "typescript6": "npm:typescript@^6.0.3",
```

Now `import("typescript")` resolves to the 7.x package (and `tsc` is the native binary), while `import("typescript6")` resolves to the full 6.x library. A tool that must call the API is pointed at the `typescript6` name — or, more often, you expose the 6.x `tsc` under a second command so build scripts can choose:

```console
$ tsc --version
Version 7.0.2

$ tsc6 --version
Version 6.0.3
```

`tsc` is your fast native build. `tsc6` is the compatibility compiler for anything still on the old API. You are not downgrading and you are not forking your config — you are running the right compiler for each job, from one project, until every tool you depend on can target the native one. When it can, you drop the `typescript6` entry and the extra command, and keep only 7.

```quiz
id: alongside-setup
question: "You need TypeScript 7 for your build but a tool that still calls the 6.x compiler API. What is the clean way to have both in one project?"
options:
  - text: "Install `typescript@7` as `typescript`, and `typescript@6` under an alias like `typescript6@npm:typescript@6`, pointing the API-bound tool at the alias"
    correct: true
  - "Downgrade the whole project to TypeScript 6 until the tool catches up"
  - "Install `typescript@7` twice under two different names"
  - "Copy the 6.x `tsc` binary into the project by hand and call it directly"
explain: "npm aliases let two versions of the same package coexist under different names. `typescript` stays 7 for the build; `typescript6` is 6 for the tool that needs the API. Each tool resolves the version it supports, and you remove the alias once the tool targets the native compiler."
```

```mistakes
- **Downgrading the whole project to 6 because one tool needs it.** You lose the native compiler's speed for the sake of a linter. Alias in a second `typescript@6` for that tool and keep building on 7.
- **Expecting `import('typescript')` to give you `createProgram` on 7.** It will not — the native package exposes `version`, not the API. If your own code calls the library, import the 6.x alias, or wait for the native API.
- **Assuming every tool needs the old API.** Most do not. A formatter like Prettier or the Biome toolchain does its own parsing and never touches the TypeScript library, so it is unaffected. Only tools that ask the type-checker questions — typed linting, some codegen — need the 6.x build.
- **Leaving the `typescript6` alias in forever.** It is a bridge for tools that have not caught up. Re-check them each upgrade; drop the alias the moment the tool supports the native compiler, so you are not shipping two TypeScripts for no reason.
```

## Practice

```task
id: alongside-two-compilers
title: Build with 7, type-check a snippet with 6
goal: |
  Work in `~/lab/alongside/pair`. Confirm both compilers are available and do
  their jobs: write a script `versions.sh` that prints the major version of the
  default `tsc` and of `tsc6`, one per line, as `build=7` and `api=6`.

  Running `sh versions.sh` should print:

  ```
  build=7
  api=6
  ```
folder: /home/learner/lab/alongside/pair
setup: |
  mkdir -p /home/learner/lab/alongside/pair
hints:
  - '`tsc --version` prints `Version 7.0.2`; `tsc6 --version` prints `Version 6.0.3`.'
  - 'Pull the major with something like `tsc --version | sed "s/Version //; s/\..*//"`.'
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
  Still in `~/lab/alongside`, a file `~/lab/alongside/compat/old.ts` must be
  emitted by the 6.x compiler (standing in for a tool that still needs it). Use
  `tsc6` to compile `old.ts` to JavaScript with `--module esnext --target es2022`,
  and confirm the emitted `old.js` exists and contains the transpiled function.

  A check that emits with `tsc6` and greps the output should print:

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
  - 'Pass the file and options: `tsc6 old.ts --module esnext --target es2022`.'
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
