---
id: tsc-and-tsgo
title: "tsc and tsgo"
summary: "While the native compiler was being built it shipped under a second name, `tsgo`, in a separate preview package, so you could run it next to the real `tsc` without replacing anything — and that is why you still see `tsgo` in blog posts and issues. At release the native compiler simply became `tsc` in the `typescript` package, with the same command-line you already use. This lesson runs the native `tsc`, reads its built-in help, generates a project with `tsc --init`, and explains exactly where the `tsgo` name came from and went."
minutes: 23
objectives:
  - "Run the native `tsc` and read its command-line help"
  - "Explain that `tsgo` was the preview command for the same native compiler"
  - "Know the native compiler ships as `tsc` in the `typescript` package at release"
  - "Generate a modern project with `tsc --init`"
sources:
  - title: "microsoft/typescript-go — building and running tsgo"
    url: https://github.com/microsoft/typescript-go
  - title: "@typescript/native-preview on npm"
    url: https://www.npmjs.com/package/@typescript/native-preview
  - title: "TypeScript Handbook: Compiler Options (the tsc CLI)"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
resources:
  - title: "TypeScript: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
    kind: docs
    note: "What `tsc --init` writes and why. Pairs with this lesson's generated config — each option there has an entry here."
  - title: "tsc CLI reference (tsconfig site)"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "Every compiler option, searchable. The native `tsc` accepts the same ones, so this stays your reference after the upgrade."
---

## The native compiler is `tsc`

When you install TypeScript 7, the command you run is the one you have always run — `tsc`. The native binary took over the name. Nothing about how you invoke it changed: `tsc` compiles the project in the current directory, `tsc -p path/to/tsconfig.json` compiles a named project, `tsc -b` builds a composite project, `tsc --init` scaffolds a config. The help text the binary prints is its own, and it opens by naming itself:

```console
$ tsc --help
tsc: The TypeScript Compiler - Version 7.0.2

COMMON COMMANDS

  tsc
  Compiles the current project (tsconfig.json in the working directory.)

  tsc app.ts util.ts
  Ignoring tsconfig.json, compiles the specified files with default compiler options.

  tsc -b
  Build a composite project in the working directory.

  tsc --init
  Creates a tsconfig.json with the recommended settings in the working directory.

  tsc -p ./path/to/tsconfig.json
  Compiles the TypeScript project located at the specified path.
```

That is the native compiler introducing itself. The commands are the same ones the JavaScript-based `tsc` printed, because the CLI was ported along with everything else. If you have a build script that calls `tsc`, it keeps working — it is now calling the fast one.

## Where `tsgo` came from

So why do the announcement, the GitHub repository, and a year of blog posts all say `tsgo`? Because the native compiler was built and previewed *before* it was ready to be the real `tsc`, and it could not take that name while the JavaScript compiler still owned it. During development it shipped as a separate npm package, `@typescript/native-preview`, which installed a command called **`tsgo`** — short for "TypeScript, in Go". You could add it to a project that still used the ordinary `tsc`, run `tsgo` on your code, and compare, with no risk to your real build:

```console
$ npm install -D @typescript/native-preview

$ npx tsgo --version
Version 7.0.0-dev.20xx...

$ npx tsgo -p tsconfig.json
```

Two compilers, two names, side by side: `tsc` was the stable JavaScript one, `tsgo` was the preview native one. That is the whole story. When the native compiler reached release quality it became the `tsc` in the `typescript` package — version 7 — and the preview name retired. So:

- `tsgo` — the command from the `@typescript/native-preview` package, used while the native compiler was in preview. Still the right thing to reach for if you want to try an in-development build next to a stable one.
- `tsc` — what the native compiler is called once it shipped as TypeScript 7. This is the command you use.

If you read `tsgo` in a document, mentally substitute "the native compiler", and know that in a released TypeScript 7 project it is spelled `tsc`.

```quiz
id: tsgo-what-is-it
question: "You find a blog post that runs `tsgo` to type-check a project. What is `tsgo`?"
options:
  - text: "The command the native compiler used while it was a preview package; released as TypeScript 7 it is just `tsc`"
    correct: true
  - "A separate, permanent tool that replaces `tsc` for Go projects"
  - "A faster mode of the old compiler you enable with a flag"
  - "A linter that runs alongside `tsc`"
explain: "The native compiler previewed as the `@typescript/native-preview` package, whose command was `tsgo`, so it could run next to the stable `tsc`. On release it became the `tsc` of TypeScript 7. `tsgo` and the released `tsc` are the same compiler under two names."
```

## `tsc --init` writes a modern config

The fastest way to see what a current TypeScript project should look like is to let the compiler write one. `tsc --init` creates a `tsconfig.json` seeded with the settings the team now recommends:

```console
$ tsc --init

$ cat tsconfig.json
{
  // Visit https://aka.ms/tsconfig to read more about this file
  "compilerOptions": {
    // File Layout
    // "rootDir": "./src",
    // "outDir": "./dist",

    // Environment Settings
    // See also https://aka.ms/tsconfig/module
    "module": "nodenext",
    "target": "esnext",
    "types": [],
    // For nodejs:
    // "lib": ["esnext"],
    // "types": ["node"],
    // and npm install -D @types/node

    // Other Outputs
    "sourceMap": true,
    "declaration": true,
    "declarationMap": true,

    // Stricter Typechecking Options
    "noUncheckedIndexedAccess": true,
    "exactOptionalPropertyTypes": true,

    // Style Options
    // "noImplicitReturns": true,
    // "noImplicitOverride": true,
    // "noUnusedLocals": true,
    // "noUnusedParameters": true,
    // "noFallthroughCasesInSwitch": true,
    // "noPropertyAccessFromIndexSignature": true,

    // Recommended Options
    "strict": true,
    "jsx": "react-jsx",
    "verbatimModuleSyntax": true,
    "isolatedModules": true,
    "noUncheckedSideEffectImports": true,
    "moduleDetection": "force",
    "skipLibCheck": true,
  }
}
```

Read that top to bottom and you have the shape of a modern project: `module: nodenext` and `target: esnext` so emit assumes a current runtime, `strict: true` on by default, `verbatimModuleSyntax` and `isolatedModules` so each file can be compiled alone, `types: []` so ambient `@types` packages are opt-in rather than swept in automatically, and a couple of the stricter checks (`noUncheckedIndexedAccess`, `exactOptionalPropertyTypes`) turned on with the merely-stylistic ones left commented for you to choose. The commented `File Layout` block shows where `rootDir` and `outDir` go when you want a `src` → `dist` tree. The next lessons dig into these defaults; the point here is that `tsc --init` is the honest starting template, written by the compiler you will build with. The module [[tsconfig-in-depth]] walks the individual options.

```quiz
id: tsc-init-defaults
question: "A teammate runs `tsc --init` on TypeScript 7 and asks why `strict` is already `true` and `types` is `[]`. What do you tell them?"
options:
  - text: "Those are the recommended modern defaults the template writes: strict checking on, and ambient `@types` packages included only when you list them"
    correct: true
  - "`tsc --init` copied them from a global config on the machine"
  - "They are required values that the compiler will not let you change"
  - "`strict: true` turns off type-checking to speed up the build"
explain: "The generated template reflects current recommendations: `strict: true` enables the strict family by default, and `types: []` means you opt into ambient type packages instead of having every `@types/*` in `node_modules` pulled in. Both are editable — they are a starting point, not a lock."
```

```mistakes
- **Installing `@typescript/native-preview` for a released project.** That package is the preview. For TypeScript 7 you install `typescript` and run `tsc`; reach for the preview package only to try an in-development build next to a stable one.
- **Expecting a `tsgo` binary after upgrading to 7.** There is no `tsgo` in a released TypeScript 7 install — the native compiler is `tsc`. If a script calls `tsgo`, it was written against the preview; point it at `tsc`.
- **Treating `tsc --init`'s output as immutable.** It is a recommended starting config, not a contract. Delete what you do not want, uncomment what you do — it is yours the moment it is written.
- **Assuming the CLI flags changed.** They did not. `tsc`, `tsc -p`, `tsc -b`, `tsc --noEmit`, `tsc --watch` all mean what they meant. Only the engine behind them is new.
```

## Practice

```task
id: tsgo-init-build
title: Scaffold and build with the native compiler
goal: |
  Work in `~/lab/native/scaffold`. Use `tsc --init` to generate a `tsconfig.json`,
  then add a `src/main.ts` and adjust the config so it compiles `src` into `dist`.
  You will need to uncomment (or add) `"rootDir": "src"` and `"outDir": "dist"` and
  make the compiler include `src`. Build it and confirm `dist/main.js` exists.

  A check that builds the project and looks for the output should print:

  ```
  compiled
  ```
folder: /home/learner/lab/native/scaffold
setup: |
  mkdir -p /home/learner/lab/native/scaffold/src
  cat > /home/learner/lab/native/scaffold/src/main.ts <<'EOF'
  export function badge(count: number): string {
    return count > 99 ? "99+" : String(count)
  }
  console.log(badge(128))
  EOF
hints:
  - 'Run `tsc --init` first, then edit the generated `tsconfig.json`.'
  - 'Set `"rootDir": "src"`, `"outDir": "dist"`, and add `"include": ["src"]` so the compiler finds `main.ts`.'
  - 'A plain `tsc` (no arguments) reads `tsconfig.json` and builds.'
checks:
  - name: The project compiles main.ts into dist
    run: cd /home/learner/lab/native/scaffold && tsc && test -f dist/main.js && echo compiled
    expect: compiled
  - name: A tsconfig.json exists
    run: cd /home/learner/lab/native/scaffold && test -f tsconfig.json && echo yes
    expect: yes
solution: |
  cd ~/lab/native/scaffold
  tsc --init
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "module": "nodenext",
      "target": "esnext",
      "strict": true
    },
    "include": ["src"]
  }
  EOF
  tsc && test -f dist/main.js && echo compiled
```
