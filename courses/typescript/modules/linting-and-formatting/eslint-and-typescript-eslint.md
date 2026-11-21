---
id: eslint-and-typescript-eslint
title: "ESLint and typescript-eslint"
summary: "A linter reads your code for patterns that are legal but wrong, such as a variable that you assign and never read, which the compiler never looks for. `typescript-eslint` is the bridge that lets ESLint read TypeScript syntax and, in its type-aware mode, your types as well. This lesson sets up the flat config of ESLint 10 with `typescript-eslint` and runs it on a file to watch it flag an unused variable. It also deals with the one sharp edge of linting in late 2026. The published `typescript-eslint` does not support the TypeScript 7 compiler yet and stops when it meets it, so the linter parses with TypeScript 6, side by side with the TypeScript 7 that builds your app."
minutes: 26
objectives:
  - "Explain what a linter checks that the type checker does not"
  - "Install ESLint and typescript-eslint, with TypeScript 6 pinned for the parser"
  - "Recognize the abort on TypeScript 7 and know why the pin is needed"
  - "Write a flat `eslint.config.mjs` with `tseslint.config` or `defineConfig`"
  - "Run `eslint` and read a rule violation that it reports"
sources:
  - title: "typescript-eslint: Getting Started"
    url: https://typescript-eslint.io/getting-started/
  - title: "ESLint: Getting Started"
    url: https://eslint.org/docs/latest/use/getting-started
  - title: "typescript-eslint support for TypeScript 7 (issue 10940)"
    url: https://github.com/typescript-eslint/typescript-eslint/issues/10940
resources:
  - title: "ESLint: Configuration Files"
    url: https://eslint.org/docs/latest/use/configure/configuration-files
    kind: docs
    note: "The reference for flat config, with the array in `eslint.config.mjs`, the way config objects merge and the `files` globs that scope a block to certain paths. Every lesson in this module builds on that shape."
  - title: "typescript-eslint: Shared Configs"
    url: https://typescript-eslint.io/users/configs/
    kind: reference
    note: "The list of ready-made configs, such as recommended, strict and stylistic and their type-checked variants, with exactly which rules each one turns on."
---

## What a linter is for

The compiler answers one question. Do the types line up? It accepts code that type-checks but is still a mistake, such as a variable that you declare and never read, an `await` that you forgot, a `==` where you meant `===` or a promise whose result floats away unhandled. None of those are type errors. They are *patterns*, and catching patterns is the job of a linter.

ESLint is the linter that the JavaScript world settled on. On its own, it understands only JavaScript, so it cannot parse a type annotation or reason about a `Promise<User>`. `typescript-eslint` is the project that teaches it both. It supplies a *parser*, which turns TypeScript into a tree that ESLint can walk, and a set of *rules* written for TypeScript code. With it in place, ESLint reads your `.ts` files, and when you ask, it consults the type checker while it reads them. The next lesson, on type-aware rules, covers that mode.

The linter does not replace `tsc`, so you run both. The compiler proves the types, and the linter checks the patterns that the compiler lets through. This module covers the linter, and [[tsconfig-in-depth]] covers the compiler side.

## The TypeScript 7 catch, up front

One fact shapes the whole setup, so get it straight before you install anything. In late 2026, the published `typescript-eslint`, version 8, does not support the TypeScript 7 native compiler. Its `package.json` declares that it needs a `typescript` from 4.8.4 up to, but not including, 6.1.0. In a project that already depends on TypeScript 7, npm refuses the install.

```console
$ npm install --save-dev --no-fund --no-audit eslint typescript-eslint
npm error code ERESOLVE
npm error ERESOLVE unable to resolve dependency tree
npm error
npm error While resolving: app@1.0.0
npm error Found: typescript@7.0.2
npm error node_modules/typescript
npm error   dev typescript@"^7.0.2" from the root project
npm error
npm error Could not resolve dependency:
npm error peer typescript@">=4.8.4 <6.1.0" from typescript-eslint@8.73.0
npm error node_modules/typescript-eslint
npm error   dev typescript-eslint@"*" from the root project
npm error
npm error Fix the upstream dependency conflict, or retry this command with --force or --legacy-peer-deps to accept an incorrect (and potentially broken) dependency resolution.
npm error
npm error
npm error For a full report see:
npm error /home/learner/.npm/_logs/2026-11-19T14_01_08_689Z-eresolve-report.txt
npm error A complete log of this run can be found in: /home/learner/.npm/_logs/2026-11-19T14_01_08_689Z-debug-0.log
```

`ERESOLVE` is the code for a dependency tree that npm cannot build. `While resolving` names the project, `app`. `Found` is the `typescript@7.0.2` that the project lists in its `devDependencies`. `Could not resolve dependency` is the peer range of `typescript-eslint@8.73.0`, which stops below 6.1.0. The `"*"` is the version that you asked for, any version, because the command named none. The last lines suggest `--force` or `--legacy-peer-deps`, which accept a tree that npm itself calls incorrect and potentially broken, and they point at two log files with the details. Force the install anyway, and every run of the linter ends like this.

```console
$ npx eslint .
typescript-eslint does not support TS 7.0.
Please see https://devblogs.microsoft.com/typescript/announcing-typescript-7-0/#running-side-by-side-with-typescript-6.0 to run typescript-eslint using the TS 6 API.
See also https://github.com/typescript-eslint/typescript-eslint/issues/10940 for tracking typescript-eslint's support for TS >=7.1

Oops! Something went wrong! :(

ESLint: 10.15.0

Error: typescript-eslint does not support TS 7.0.
    at Object.<anonymous> (/home/learner/lab/linting-and-formatting/app/node_modules/typescript-eslint/dist/index.js:52:11)
    …
$ echo $?
2
```

No files are linted. `typescript-eslint` checks the version of the `typescript` package that it loads, and it throws when it finds 7.x. The first three lines are its own message, and it points at the fix, which is to run the linter against the TypeScript 6 API. `Oops! Something went wrong! :(` and the version line under it are how ESLint reports a crash. The error repeats after them with a stack trace of about ten lines, trimmed here, that ends in the module loader of Node. The exit status is `2`, which ESLint uses for a crash or a broken config, while `1` means that it found lint errors. Support for 7.1 and later is tracked in the issue that the message links. Until it lands, the pin below is how a TypeScript 7 codebase gets linted.

So your application compiles and type-checks with TypeScript 7, the `tsc` that is version 7.0.2 in this sandbox, and the linter parses with a TypeScript 6 that lives in the `node_modules` of the project. They coexist. The sandbox also has TypeScript 6 as the `tsc6` command and the `typescript6` package, which [[the-compiler-api]] uses, but `typescript-eslint` imports the package named `typescript`, so the linting project installs its own.

```quiz
id: lf-eslint-ts7
question: "You run `npx eslint .` in a TypeScript 7 project, and it prints \"typescript-eslint does not support TS 7.0\" and stops. What is going on?"
options:
  - text: "typescript-eslint refuses to run, because the published version does not support TypeScript 7 yet, so the linter needs a pinned TypeScript 6"
    correct: true
  - "ESLint is installed wrong, because a clean install would lint the file"
  - "Your `eslint.config.mjs` has a syntax error, because a bad config stops every run"
  - "TypeScript 7 removed linting, because the native compiler has no syntax tree"
explain: "typescript-eslint version 8 checks the version of `typescript` that it loads and throws on 7.x. It is not a broken install or a config bug but a deliberate guard. The fix is to give the linter a TypeScript 6 to parse with, which is why the setups in this module install `typescript@6`."
```

## Installing the linter

Make a project folder and install the three pieces, ESLint, the `typescript-eslint` package and TypeScript 6 for the parser. `npm init -y` writes a default `package.json`, and `--save-dev` records the three as development dependencies, because nothing here ships to users. `--no-fund` and `--no-audit` drop the funding note and the security report that npm otherwise prints after an install.

```console
$ mkdir -p ~/lab/linting-and-formatting/basic
$ cd ~/lab/linting-and-formatting/basic
$ npm init -y > /dev/null
$ npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6

added 96 packages in 968ms
```

`added 96 packages` counts the three that you named and everything that they depend on. The count and the time depend on the versions and on what the npm cache already holds. Check what landed. The line to look at is `typescript`, which is 6, not 7.

```console
$ npm ls --depth=0
basic@1.0.0 /home/learner/lab/linting-and-formatting/basic
├── eslint@10.15.0
├── typescript-eslint@8.73.0
└── typescript@6.0.3
```

The first line is the project, which `npm init -y` named after its folder, and the three lines under it are its direct dependencies. Your versions may be newer, because the install takes the latest release of each package, and only `typescript@6` holds a major version. `eslint@10` is the current major, where the flat config file is the only config format. `typescript-eslint@8` is the helper. `typescript@6.0.3` is the version that the parser uses, and your build still runs the TypeScript 7 `tsc`. The two never meet, because `typescript-eslint` resolves `typescript` from its own place in `node_modules`, and the copy in this project comes first. Leave `typescript@6` out of the command, and npm still installs 6.0.3 to satisfy the peer range, but naming it records the pin in `package.json`.

## The flat config

ESLint reads its settings from one file named `eslint.config.mjs`, or `eslint.config.js` in a package with `"type": "module"`. The file exports an *array* of config objects, and ESLint merges them in order and applies them to your files. The `.mjs` extension matters. Flat config is written with the `import` and `export` of ES modules, and `.mjs` tells Node to load the file as a module whatever `package.json` says. That matters here, because `npm init -y` writes `"type": "commonjs"`.

`typescript-eslint` gives you a helper, `tseslint.config(...)`, which builds that array and checks its shape. The smallest useful config turns on the recommended rules of the project.

```console
$ cat eslint.config.mjs
import tseslint from "typescript-eslint"

export default tseslint.config(tseslint.configs.recommended)
```

`tseslint.configs.recommended` is a curated set of rules that the maintainers consider worth having on every project, rules that almost always point at bugs. A later lesson in this module takes apart what is in it and the larger sets beside it.

typescript-eslint has marked `tseslint.config` as deprecated, because ESLint now ships the same helper as `defineConfig` in `eslint/config`, and your editor may show the name struck through. It still works, and the setups in this module use it, but a new project can write the same config this way, with the same result.

```text
import { defineConfig } from "eslint/config"
import tseslint from "typescript-eslint"

export default defineConfig(tseslint.configs.recommended)
```

## Running it

Point ESLint at the folder. This file assigns a variable and never uses it. That is legal TypeScript and nothing to the type checker, and it is exactly the kind of thing that a linter exists to notice.

```console
$ cat greet.ts
function greet(name: string) {
  const greeting = "hello"
  return `hi, ${name}`
}

console.log(greet("ada"))
```

```console
$ npx eslint .

/home/learner/lab/linting-and-formatting/basic/greet.ts
  2:9  error  'greeting' is assigned a value but never used  @typescript-eslint/no-unused-vars

✖ 1 problem (1 error, 0 warnings)

$ echo $?
1
```

`npx` runs the `eslint` that this project installed. The report groups the problems by file, so the path of `greet.ts` comes first. Under it is one line for each problem, with the position `2:9`, which is line 2 and column 9, the severity `error`, the message and, on the right, the *rule* that fired, `@typescript-eslint/no-unused-vars`. The rule name is the most important part, because it tells you which rule to read, tune or turn off. The last line counts the problems by severity. ESLint exits with status 1 when it finds an error, and a CI step reads that status the same way that it reads the status of `vitest run` in [[testing]].

Delete the dead `const greeting`, and the run prints nothing and exits with `0`. A clean lint is a quiet lint.

```mistakes
- **Installing TypeScript 7 for the linter.** npm refuses the install with `ERESOLVE`, and a forced install makes every run stop with `typescript-eslint does not support TS 7.0.` Pin `typescript@6` in the linting project until support for TypeScript 7 ships. Your app can still build with 7.
- **Writing `eslint.config.js` in a CommonJS package.** Flat config uses `import` and `export`, and `npm init -y` writes `"type": "commonjs"`. The `.js` file then fails to load with `SyntaxError: Cannot use import statement outside a module`. Name it `eslint.config.mjs`, and the problem goes away.
- **Expecting the linter to find type errors.** It does not, because that is the job of `tsc`. The linter finds unused variables, floating promises and style issues, so run both.
- **Reading the message and ignoring the rule name.** The right-hand column, `@typescript-eslint/no-unused-vars`, is how you look the rule up or turn it off. The message is for people, and the rule name is what you act on.
```

## Practice

```task
id: lf-eslint-setup
title: Lint a file and catch an unused variable
goal: |
  Work in `~/lab/linting-and-formatting/basic`. The setup installs ESLint, typescript-eslint and TypeScript 6, and writes an `eslint.config.mjs` that uses `tseslint.configs.recommended`. Write `order.ts` with a function that declares a `const` that it never uses, then run `npx eslint order.ts` and confirm that ESLint reports the rule `@typescript-eslint/no-unused-vars`.

  The check runs `npx eslint order.ts`, looks for `no-unused-vars` in the report, and must print exactly:

  ```
  found
  ```
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/basic
  cd /home/learner/lab/linting-and-formatting/basic
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf 'import tseslint from "typescript-eslint"\n\nexport default tseslint.config(tseslint.configs.recommended)\n' > eslint.config.mjs
hints:
  - 'Declare something like `const unused = 1` inside the function and never read it.'
  - 'Run `npx eslint order.ts`.'
  - 'The rule that fires is `@typescript-eslint/no-unused-vars`, in the right-hand column of the report.'
checks:
  - name: ESLint reports the unused-variable rule
    run: 'cd /home/learner/lab/linting-and-formatting/basic && npx eslint order.ts 2>/dev/null | grep -q "no-unused-vars" && echo found'
    expect: found
solution: |
  cd ~/lab/linting-and-formatting/basic
  cat > order.ts <<'EOF'
  export function total(prices: number[]): number {
    const discount = 0.1
    return prices.reduce((sum, p) => sum + p, 0)
  }

  console.log(total([10, 20]))
  EOF
  npx eslint order.ts
```
