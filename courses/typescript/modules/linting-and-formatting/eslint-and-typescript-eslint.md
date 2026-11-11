---
id: eslint-and-typescript-eslint
title: "ESLint and typescript-eslint"
summary: "A linter reads your code the way the compiler never does — looking for patterns that are legal but wrong, like a variable you assign and never read — and `typescript-eslint` is the bridge that lets ESLint understand TypeScript syntax and, in its type-aware mode, your types as well. This lesson sets up ESLint 10's flat config with the `typescript-eslint` helper, runs it on a file to watch it flag an unused variable, and confronts the one sharp edge of doing this in late 2026: the published `typescript-eslint` does not yet support the TypeScript 7 compiler and aborts outright against it, so you pin TypeScript 6 as the version the linter parses with — side by side with the TypeScript 7 that builds your app."
minutes: 26
objectives:
  - "Explain what a linter checks that the type-checker does not"
  - "Install ESLint and typescript-eslint, pinning TypeScript 6 for the parser"
  - "Recognise the TS7 abort and know why the pin is needed"
  - "Write a flat `eslint.config.mjs` with `tseslint.config`"
  - "Run `eslint` and read a rule violation it reports"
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
    note: "The reference for flat config — the `eslint.config.mjs` array, how config objects merge, and the `files` globs that scope a block to certain paths. The shape every lesson in this module builds on."
  - title: "typescript-eslint: Shared Configs"
    url: https://typescript-eslint.io/users/configs/
    kind: reference
    note: "The list of ready-made configs — recommended, strict, stylistic, and their type-checked variants — with exactly which rules each one turns on."
---

## What a linter is for

The compiler answers one question: do the types line up? It will happily accept code that type-checks but is still a mistake — a variable you declare and never read, an `await` you forgot, a `==` where you meant `===`, a promise whose result floats away unhandled. None of those are type errors. They are *patterns*, and catching patterns is a linter's job.

ESLint is the linter the JavaScript world settled on. On its own it only understands JavaScript, so it cannot parse a type annotation or reason about a `Promise<User>`. `typescript-eslint` is the project that teaches it both: it supplies a **parser** that turns TypeScript into a tree ESLint can walk, and a set of **rules** written specifically for TypeScript code. With it in place, ESLint reads your `.ts` files and, when you ask, consults the type-checker while it does — the subject of the next lesson, on type-aware rules.

The linter does not replace `tsc`. You run both: the compiler proves the types, the linter polices everything the compiler shrugs at. This module covers the linter; [[tsconfig-in-depth]] covered the compiler side.

## The TypeScript 7 catch, up front

There is one thing to get straight before installing anything, because it shapes the whole setup. As of late 2026 the published `typescript-eslint` (version 8) does **not** support the TypeScript 7 native compiler. It does not warn and carry on — it stops. Point it at a project whose `typescript` is version 7 and every run ends like this:

```console
$ npx eslint .
typescript-eslint does not support TS 7.0.
Please see https://devblogs.microsoft.com/typescript/announcing-typescript-7-0/#running-side-by-side-with-typescript-6.0 to run typescript-eslint using the TS 6 API.
See also https://github.com/typescript-eslint/typescript-eslint/issues/10940 for tracking typescript-eslint's support for TS >=7.1

Oops! Something went wrong! :(

ESLint: 10.14.0

Error: typescript-eslint does not support TS 7.0.
```

No files are linted. The tool checks the version of the `typescript` package it resolves and refuses to run against 7.x. The message itself points at the fix: run the linter against the **TypeScript 6 API**, side by side with your TypeScript 7 app. Support for 7.1 and later is tracked in the issue above; until it lands, the pin below is how everyone lints a TypeScript 7 codebase.

So the plan is: your application compiles and type-checks with TypeScript 7 (`tsc`, version 7.0.2 in this sandbox), and the linter parses with a TypeScript 6 that lives in the project's own `node_modules`. They coexist. The sandbox keeps a `typescript6` package and a `tsc6` command for exactly this kind of tool.

```quiz
id: lf-eslint-ts7
question: "You run `npx eslint .` in a TypeScript 7 project and it prints \"typescript-eslint does not support TS 7.0\" and stops. What is going on?"
options:
  - text: "The published typescript-eslint does not yet support the TS 7 compiler; it aborts rather than lint, and you pin TypeScript 6 for the linter"
    correct: true
  - "ESLint is installed incorrectly and must be reinstalled"
  - "Your eslint.config.mjs has a syntax error"
  - "TypeScript 7 removed the linting API, so linting is no longer possible"
explain: "typescript-eslint v8 checks the resolved TypeScript version and refuses to run against 7.x. It is not a broken install or a config bug — it is a deliberate guard. The fix is to give the linter a TypeScript 6 to parse with, which is why the demos install `typescript@6`."
```

## Installing the linter

Make a project and install the three pieces: ESLint, the `typescript-eslint` helper, and TypeScript 6 for the parser. The `--save-dev` records them as development dependencies; nothing here ships to users.

```console
$ npm install --save-dev eslint typescript-eslint typescript@6

added 101 packages in 24s
```

Check what landed. The point of interest is the `typescript` line — it is 6, not 7:

```console
$ cd ~/lab/linting-and-formatting/basic

$ npm ls --depth=0
lint-basic@1.0.0 /home/learner/lab/linting-and-formatting/basic
├── eslint@10.14.0
├── typescript-eslint@8.72.2
└── typescript@6.0.3
```

`eslint@10` is the current major, where the flat config file is the only config format. `typescript-eslint@8` is the helper. `typescript@6.0.3` is the version the parser will use. Your actual build still runs the TypeScript 7 `tsc` — these two never meet, because `typescript-eslint` only ever loads the `typescript` it finds next to itself in this project's `node_modules`.

## The flat config

ESLint is configured by a single file named `eslint.config.mjs` (or `.js` with `"type": "module"` set). It exports an **array** of config objects; ESLint merges them in order and applies them to your files. The `.mjs` extension matters: flat config is written with ES module `import`/`export`, and `.mjs` tells Node to treat the file as a module without any package.json setting.

`typescript-eslint` gives you a helper, `tseslint.config(...)`, that builds that array for you and keeps the types honest. The smallest useful config turns on the project's recommended rules:

```console
$ cd ~/lab/linting-and-formatting/basic

$ cat eslint.config.mjs
import tseslint from "typescript-eslint"

export default tseslint.config(tseslint.configs.recommended)
```

`tseslint.configs.recommended` is a curated set of rules the maintainers consider worth having on every project — things that are almost always bugs. A later lesson in this module takes apart what is in it and the larger sets beside it.

## Running it

Point ESLint at the directory. Here is a file with a variable that is assigned and never used — legal TypeScript, a type-checker non-event, exactly the kind of thing a linter exists to notice:

```console
$ cd ~/lab/linting-and-formatting/basic

$ cat greet.ts
function greet(name: string) {
  const greeting = "hello"
  return `hi, ${name}`
}

console.log(greet("ada"))
```

```console
$ cd ~/lab/linting-and-formatting/basic

$ npx eslint .
/home/learner/lab/linting-and-formatting/basic/greet.ts
  2:9  error  'greeting' is assigned a value but never used  @typescript-eslint/no-unused-vars

✖ 1 problem (1 error, 0 warnings)
```

The report is one line per problem: the position (`2:9`), the severity (`error`), the message, and — on the right — the **rule** that fired, `@typescript-eslint/no-unused-vars`. The rule name is the most important part: it tells you which rule to read, tune, or switch off. ESLint also exits with a non-zero status when it finds an error, which is what makes it useful in a CI gate (see [[testing]] and the CI section of this module's later lessons).

Delete the dead `const greeting`, and the run goes silent — no output, exit `0`. A clean lint is a quiet lint.

```mistakes
- **Installing TypeScript 7 for the linter and hitting the abort.** `typescript-eslint` v8 refuses to run against 7.x. Pin `typescript@6` in the linting project until TS7 support ships; your app can still build with 7.
- **Writing `eslint.config.js` without `"type": "module"`.** Flat config uses `import`/`export`. In a CommonJS project the `.js` file fails to load with "Cannot use import statement outside a module". Name it `eslint.config.mjs` and the problem disappears.
- **Expecting the linter to find type errors.** It does not; `tsc` does. The linter finds unused variables, floating promises, and style issues. Run both.
- **Reading the message and ignoring the rule name.** The right-hand column — `@typescript-eslint/no-unused-vars` — is how you look the rule up or turn it off. The prose message is for humans; the rule id is for acting on it.
```

## Practice

```task
id: lf-eslint-setup
title: Lint a file and catch an unused variable
goal: |
  Work in `~/lab/linting-and-formatting/basic`. The setup installs ESLint, typescript-eslint, and TypeScript 6, and writes an `eslint.config.mjs` using `tseslint.configs.recommended`. Write `order.ts` containing a function that declares a `const` it never uses, then run `npx eslint order.ts` and confirm ESLint reports the `@typescript-eslint/no-unused-vars` rule.

  A passing run of the linter on a file with a dead variable prints a line ending in the rule name `@typescript-eslint/no-unused-vars`.
setup: |
  mkdir -p /home/learner/lab/linting-and-formatting/basic
  cd /home/learner/lab/linting-and-formatting/basic
  npm init -y >/dev/null 2>&1
  npm install --save-dev --no-fund --no-audit eslint typescript-eslint typescript@6 >/dev/null 2>&1
  printf 'import tseslint from "typescript-eslint"\n\nexport default tseslint.config(tseslint.configs.recommended)\n' > eslint.config.mjs
hints:
  - 'Declare something like `const unused = 1` inside the function and never read it.'
  - 'Run `npx eslint order.ts`.'
  - 'The rule that fires is `@typescript-eslint/no-unused-vars`; it appears in the right-hand column of the report.'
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
