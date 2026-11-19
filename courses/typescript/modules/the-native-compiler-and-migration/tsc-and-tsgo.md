---
id: tsc-and-tsgo
title: "tsc and tsgo"
summary: "While the native compiler was being built, it shipped under a second name, `tsgo`, in a separate preview package, so that you could run it next to the real `tsc` without replacing anything. That is why you still see `tsgo` in blog posts and issues. At release, the native compiler became `tsc` in the `typescript` package, with the command line that you already use. This lesson runs the native `tsc`, reads its built-in help, looks at the preview package and generates a project with `tsc --init`."
minutes: 23
objectives:
  - "Run the native `tsc` and read its command-line help"
  - "Explain that `tsgo` was the preview command for the same native compiler"
  - "Know that the native compiler ships as `tsc` in the `typescript` package"
  - "Generate a modern project with `tsc --init`"
sources:
  - title: "microsoft/typescript-go: building and running tsgo"
    url: https://github.com/microsoft/typescript-go
  - title: "@typescript/native-preview on npm"
    url: https://www.npmjs.com/package/@typescript/native-preview
  - title: "TypeScript Handbook: Compiler Options (the tsc CLI)"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
resources:
  - title: "TypeScript: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
    kind: docs
    note: "What `tsc --init` writes and why. It pairs with the config that this lesson generates, because each option there has an entry here."
  - title: "tsc CLI reference (tsconfig site)"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "Every compiler option, with a search box. The native `tsc` accepts the same options, apart from the ones that TypeScript 7 removed, so it stays your reference after the upgrade."
---

## The native compiler is `tsc`

When you install TypeScript 7, the command that you run is the one that you have always run, `tsc`. The native binary took over the name, and nothing about how you call it changed.

- `tsc` compiles the project in the current folder.
- `tsc -p path/to/tsconfig.json` compiles a named project.
- `tsc -b` builds a composite project.
- `tsc --init` writes a starting config.

The help text that the binary prints is its own, and it opens by naming itself.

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

  tsc --help --all
  An expanded version of this information, showing all possible compiler options

  tsc --noEmit
  tsc --target esnext
  Compiles the current project, with additional settings.

COMMAND LINE FLAGS

--help, -h
Print this message.
…
```

The first line names the compiler and its version. `COMMON COMMANDS` lists each command with a line about what it does, and `COMMAND LINE FLAGS` starts the full list of flags, which runs to about 140 lines and is trimmed here. `tsc6 --help` prints the same common commands word for word, apart from its version, because the command line was ported along with everything else. A build script that calls `tsc` keeps working, and it now calls the fast compiler.

One entry is out of date in both. `tsc app.ts util.ts` says that it ignores `tsconfig.json`, but when a `tsconfig.json` is present, both compilers now stop with TS5112 and ask for `--ignoreConfig`, as the practice in the previous lesson showed.

## Where `tsgo` came from

So why do the announcement, the GitHub repository and a year of blog posts all say `tsgo`? The native compiler was built and previewed before it was ready to be the real `tsc`, and it could not take that name while the JavaScript compiler still owned it. During development, it shipped as a separate npm package, `@typescript/native-preview`, which installs a command called `tsgo`, short for "TypeScript in Go". The registry still has it.

```console
$ npm view @typescript/native-preview dist-tags bin
dist-tags = { beta: '7.0.0-dev.20260421.2', latest: '7.0.0-dev.20260707.2' }
bin = { tsgo: 'bin/tsgo' }
```

`npm view` prints each field that you ask for as `field = value`. `dist-tags` shows that the last build, behind `latest`, is a development build of 7.0.0 dated 7 July 2026, from before the release of 7.0. `bin` shows the one command that the package installs, `tsgo`. You could add it to a project that still used the ordinary `tsc`, run `tsgo` on your code and compare, with no risk to your real build.

```console
$ mkdir -p ~/lab/native/preview

$ cd ~/lab/native/preview

$ printf '{ "name": "preview", "private": true }\n' > package.json

$ npm install -D @typescript/native-preview

added 2 packages, and audited 3 packages in 4s

found 0 vulnerabilities

$ npx tsgo --version
Version 7.0.0-dev.20260707.2
```

npm adds two packages, the preview itself and the native binary for your platform, which it picks as an optional dependency. `npx tsgo` runs the command from `node_modules/.bin`, and it reports the development version. It accepts the same flags as `tsc`, so `npx tsgo -p tsconfig.json` type-checks a project the same way.

There were two compilers with two names, side by side. `tsc` was the stable JavaScript one, and `tsgo` was the native preview. When the native compiler reached release quality, it became the `tsc` in the `typescript` package, version 7, and the preview name retired.

- `tsgo` is the command from the `@typescript/native-preview` package, used while the native compiler was in preview. That package stopped at the build above, and nightly builds of the next version now ship as `typescript@next`, such as `7.1.0-dev.20261119.1`, a version that moves every night.
- `tsc` is the name of the native compiler since it shipped as TypeScript 7. This is the command that you use.

If you read `tsgo` in a document, read it as the native compiler, and know that in a project on TypeScript 7 it is spelled `tsc`.

```quiz
id: tsgo-what-is-it
question: "You find a blog post that runs `tsgo` to type-check a project. What is `tsgo`?"
options:
  - text: "The command of the native compiler while it was a preview package, because it could not take the name `tsc` yet, and in TypeScript 7 it is `tsc`"
    correct: true
  - "A separate, permanent tool that replaces `tsc` for Go projects, because it is written in Go"
  - "A faster mode of the old compiler, because a flag switches it on"
  - "A linter that runs alongside `tsc`, because it checks style"
explain: "The native compiler was previewed as the `@typescript/native-preview` package, whose command was `tsgo`, so that it could run next to the stable `tsc`. On release, it became the `tsc` of TypeScript 7. `tsgo` and the released `tsc` are the same compiler under two names."
```

## `tsc --init` writes a modern config

The fastest way to see what a current TypeScript project should look like is to let the compiler write one. `tsc --init` creates a `tsconfig.json` filled with the settings that the team now recommends.

```console
$ mkdir -p ~/lab/native/init

$ cd ~/lab/native/init

$ tsc --init
Created a new tsconfig.json

You can learn more at https://aka.ms/tsconfig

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

`tsc --init` reports that it created the file and points at the documentation. The file is JSON with comments and trailing commas, which `tsconfig.json` allows. Read it from top to bottom, and you have the shape of a modern project.

- `File Layout` is commented out. It shows where `rootDir` and `outDir` go when you want a `src` to `dist` tree.
- `module: nodenext` and `target: esnext` make the emitted code assume a current runtime. `types: []` means that ambient `@types` packages come in only when you list them, and the comments below it show how to add Node.
- `Other Outputs` turns on source maps and declarations with their own maps.
- Two of the stricter checks, `noUncheckedIndexedAccess` and `exactOptionalPropertyTypes`, are on, and the checks that are only about style are left commented for you to choose.
- `strict: true` turns on the strict family. `verbatimModuleSyntax` and `isolatedModules` make sure that each file can be compiled on its own, and `skipLibCheck` skips checking the `.d.ts` files of dependencies.

The next lessons dig into these defaults. The point here is that `tsc --init` is an honest starting template, written by the compiler that you build with. [[tsconfig-in-depth]] walks through the individual options.

```quiz
id: tsc-init-defaults
question: "A teammate runs `tsc --init` on TypeScript 7 and asks why `strict` is already `true` and `types` is `[]`. What do you tell them?"
options:
  - text: "Those are the recommended modern settings that the template writes, because strict checking should be on, and ambient `@types` packages should come in only when you list them"
    correct: true
  - "`tsc --init` copied them from a global config on the machine, because it reads one first"
  - "They are required values that the compiler will not let you change, because TypeScript 7 locks them"
  - "`strict: true` turns off type-checking to speed up the build, because strict mode skips work"
explain: "The generated template reflects current recommendations. `strict: true` turns on the strict family, and `types: []` means that you opt into ambient type packages instead of having every `@types/*` in `node_modules` pulled in. Both are editable, because they are a starting point, not a lock."
```

```mistakes
- **Installing `@typescript/native-preview` for a released project.** That package was the preview, and its last build predates 7.0. For TypeScript 7, install `typescript` and run `tsc`. To try the next version early, install `typescript@next`.
- **Expecting a `tsgo` binary after upgrading to 7.** A TypeScript 7 install has no `tsgo`, because the native compiler is `tsc`. A script that calls `tsgo` was written against the preview, so point it at `tsc`.
- **Treating the output of `tsc --init` as fixed.** It is a recommended starting config, not a contract. Delete what you do not want and uncomment what you do. It is yours the moment that it is written.
- **Assuming that the flags of the command line changed.** They did not. `tsc`, `tsc -p`, `tsc -b`, `tsc --noEmit` and `tsc --watch` all mean what they meant. Only the engine behind them is new.
```

## Practice

```task
id: tsgo-init-build
title: Scaffold and build with the native compiler
goal: |
  Work in `~/lab/native/scaffold`, where `src/main.ts` is already written. Use `tsc --init` to generate a `tsconfig.json`, then adjust it so that it compiles `src` into `dist`. Set `"rootDir": "src"` and `"outDir": "dist"`, by uncommenting them or adding them, and make the compiler include `src`. Build it, and confirm that `dist/main.js` exists.

  One check confirms that `tsconfig.json` exists and prints `yes`. The other runs `tsc` and must print exactly:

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
  - 'Set `"rootDir": "src"` and `"outDir": "dist"`, and add `"include": ["src"]`, so that the compiler finds `main.ts`.'
  - 'A plain `tsc`, with no arguments, reads `tsconfig.json` and builds.'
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
