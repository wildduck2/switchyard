---
id: the-shape-of-a-project
title: The shape of a project
summary: "Single files are for trying things out; real work lives in a project. A project has two configuration files — package.json, which names it and lists its dependencies and scripts, and tsconfig.json, which holds every compiler setting in one place so you never pass flags by hand again. With those in place, a bare `tsc` reads the config, compiles every file under it, and writes the output where you told it. This lesson builds that skeleton and runs it."
minutes: 30
objectives:
  - Create a package.json and say what it is for
  - Generate a tsconfig.json and read its essential fields
  - Lay out source under src/ and build output into dist/
  - Compile a whole project with a bare `tsc`, no file arguments
  - Add a build script and run the compiled program
sources:
  - title: "TypeScript Handbook: tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
  - title: "tsconfig reference: rootDir and outDir"
    url: https://www.typescriptlang.org/tsconfig/#rootDir
  - title: "npm: package.json fields"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
resources:
  - title: "Node.js: the package.json type field"
    url: https://nodejs.org/api/packages.html#type
    kind: docs
    note: "Why `\"type\": \"module\"` matters — it decides whether Node loads your emitted files as ES modules or CommonJS. The runtime half of the module setup this lesson pairs with nodenext."
  - title: "The tsconfig reference"
    url: https://www.typescriptlang.org/tsconfig/
    kind: reference
    note: "Every compiler option with a short explanation. You will come back to this constantly; bookmark it now. The deep tour is the module tsconfig-in-depth."
---

## Two files make a project

A loose `.ts` file is fine for a quick test. Anything you will come back to wants a **project**: a folder with two configuration files at its root.

- **`package.json`** names the project, records its version, lists the libraries it depends on, and holds the scripts you run (build, test, start). Node and npm read it. Every JavaScript or TypeScript project has one.
- **`tsconfig.json`** holds the compiler settings — target, module system, where the source is, where the output goes, how strict to be. Its presence is what tells `tsc` "this folder is a TypeScript project," and it means you set the options once here instead of typing flags on every call.

Build both and the daily commands get shorter, not longer: a bare `tsc` does the whole project.

## package.json

`npm init -y` writes a starter `package.json` (the `-y` accepts every default):

```console runnable
$ mkdir -p ~/lab/running-typescript/project

$ cd ~/lab/running-typescript/project

$ npm init -y
Wrote to /home/learner/lab/running-typescript/project/package.json
```

Open it and set it to this — a name, a version, `"type": "module"` so Node treats your files as modern ES modules, and a `build` script:

```console runnable
$ cat > package.json <<'EOF'
{
  "name": "hello-project",
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "build": "tsc"
  }
}
EOF
```

The `scripts` block is the useful part: `"build": "tsc"` means `npm run build` will run `tsc` for you. Scripts give every project the same command names no matter what tool is underneath, so a newcomer runs `npm run build` without knowing or caring that it is `tsc`.

## tsconfig.json

`tsc --init` generates a `tsconfig.json`:

```console runnable
$ tsc --init

Created a new tsconfig.json

You can learn more at https://aka.ms/tsconfig
```

The generated file is long and full of commented-out options — a menu of everything you *could* set, with the modern defaults turned on. You do not need most of it yet. Replace it with a short, explicit config so every field is one you understand:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "target": "es2022",
    "module": "nodenext",
    "rootDir": "src",
    "outDir": "dist",
    "strict": true
  }
}
EOF
```

Five fields, and each one earns its place:

- **`target`** — which JavaScript version to emit. `es2022` is modern and runs on any current Node. You saw targets change the output earlier in this module.
- **`module`** — which module system to use for `import`/`export`. `nodenext` tells the compiler to follow Node's own rules, which pairs with the `"type": "module"` you put in `package.json`.
- **`rootDir`** — where your source lives: `src`.
- **`outDir`** — where compiled JavaScript goes: `dist`. Keeping source and output in separate folders means you never mix a `.ts` with its generated `.js`.
- **`strict`** — turn on the full set of strict type-checks. Always start a project with this on; [[tsconfig-in-depth]] explains each check it enables.

```quiz
id: project-tsconfig-purpose
question: What does having a `tsconfig.json` in a folder do?
options:
  - It installs TypeScript
  - text: It marks the folder as a TypeScript project and holds the compiler settings, so a bare `tsc` compiles the whole project with those options
    correct: true
  - It runs the program
  - It is required by Node to start
explain: "`tsconfig.json` is the compiler's configuration. Its presence lets you run `tsc` with no arguments — the compiler reads the file, applies the options, and builds every source file it covers. Node does not read it; `node` runs the emitted JavaScript."
```

## Source in, output out

Put the code under `src`. Here is a two-file project: a helper and an entry point that imports it.

```console runnable
$ mkdir -p src

$ cat > src/greet.ts <<'EOF'
export function greet(who: string): string {
  return `Hello, ${who}!`
}
EOF

$ cat > src/index.ts <<'EOF'
import { greet } from "./greet.js"

console.log(greet("TypeScript"))
EOF
```

One thing to notice: `index.ts` imports from `"./greet.js"` — with a `.js` extension — even though the file on disk is `greet.ts`. Under `nodenext`, the import path names the *output* file that will exist at runtime, not the source. It looks odd now; the module [[module-resolution]] explains exactly why. For today, the rule is: import your own files with a `.js` extension.

Now compile the whole project with a bare `tsc` — no file names:

```console runnable
$ tsc

$ find dist -type f | sort
dist/greet.js
dist/index.js
```

`tsc` read `tsconfig.json`, found every `.ts` under `src`, type-checked it, and wrote the JavaScript under `dist` — both files, in one command. That is the payoff of the config: you never list files or pass flags again. Look at what it emitted and run it:

```console runnable
$ cat dist/index.js
import { greet } from "./greet.js";
console.log(greet("TypeScript"));

$ node dist/index.js
Hello, TypeScript!
```

The emitted `index.js` kept the `import { greet } from "./greet.js"` — and now that path is correct, because `dist/greet.js` really does exist beside it. The program runs and prints the greeting. Since `package.json` has the `build` script, `npm run build` does the same compile, which is the command you will actually type day to day.

```quiz
id: project-bare-tsc
question: With a `tsconfig.json` present, you run `tsc` with no file arguments. What happens?
options:
  - Nothing, because you did not name a file
  - It prints the version
  - text: It reads the config and compiles every source file the config covers, writing output to the configured outDir
    correct: true
  - It starts a REPL
explain: "A bare `tsc` looks for `tsconfig.json`, reads the options, and compiles the whole project — every file under `rootDir`/`include` — into `outDir`. Naming files on the command line is for one-offs; a real project leans on the config so the command stays short."
```

```mistakes
- **Passing a filename to `tsc` in a configured project.** `tsc src/index.ts` ignores your `tsconfig.json` entirely and compiles that one file with default options. In a project, run a bare `tsc` so the config applies.
- **Mixing source and output in one folder.** Without `rootDir`/`outDir`, the `.js` files land next to your `.ts` files and clutter everything. Keep `src` and `dist` apart.
- **Importing your own files with a `.ts` extension under nodenext.** The compiler rejects it; the import path names the emitted `.js`. Write `./greet.js` even though the source is `greet.ts`.
- **Forgetting `\"type\": \"module\"` while using `import`/`export`.** With `module: nodenext`, the `package.json` type decides how Node loads the output. Mismatches produce confusing runtime errors that have nothing to do with your types.
```

## Practice

```task
id: project-build
title: Build and run a project
goal: |
  Create a project in `~/lab/running-typescript/build-me` with this layout:

  - `package.json` with `"type": "module"`
  - `tsconfig.json` setting `rootDir` to `src`, `outDir` to `dist`, `module` to `nodenext`, and `strict` on
  - `src/math.ts` exporting a function `add(a: number, b: number): number`
  - `src/index.ts` that imports `add` (remember the `.js` extension) and prints `2 + 3 = 5`

  Compile with a bare `tsc`, then run `node dist/index.js`. It must print `2 + 3 = 5`.
setup: |
  mkdir -p /home/learner/lab/running-typescript/build-me
hints:
  - 'Import with the output extension: `import { add } from "./math.js"`.'
  - 'Build the whole project with a bare `tsc` from the project root, not `tsc src/index.ts`.'
  - 'Print with a template literal: `console.log(`2 + 3 = ${add(2, 3)}`)`.'
checks:
  - name: A bare tsc builds the project and the output exists
    run: cd /home/learner/lab/running-typescript/build-me && tsc && test -f dist/index.js && test -f dist/math.js && echo built
    expect: built
  - name: Running the compiled entry point prints the expected line
    run: cd /home/learner/lab/running-typescript/build-me && node dist/index.js
    expect: '2 + 3 = 5'
solution: |
  mkdir -p ~/lab/running-typescript/build-me/src
  cd ~/lab/running-typescript/build-me
  cat > package.json <<'EOF'
  {
    "name": "build-me",
    "version": "1.0.0",
    "type": "module",
    "scripts": { "build": "tsc" }
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "target": "es2022",
      "module": "nodenext",
      "rootDir": "src",
      "outDir": "dist",
      "strict": true
    }
  }
  EOF
  cat > src/math.ts <<'EOF'
  export function add(a: number, b: number): number {
    return a + b
  }
  EOF
  cat > src/index.ts <<'EOF'
  import { add } from "./math.js"

  console.log(`2 + 3 = ${add(2, 3)}`)
  EOF
  tsc
  node dist/index.js
```

```task
id: project-outdir
title: Prove the config controls the output
goal: |
  Using the project you built in the previous task (`~/lab/running-typescript/build-me`), change `outDir` in `tsconfig.json` from `dist` to `build`, then run a bare `tsc` again.

  Confirm the compiled JavaScript now appears under `build/` instead of `dist/` — the config, not the command, decides where output lands.
setup: |
  mkdir -p /home/learner/lab/running-typescript/build-me
hints:
  - 'Edit just the one line in `tsconfig.json`: `"outDir": "build"`.'
  - 'Run a bare `tsc` from the project root after the edit.'
  - 'Check with `test -f build/index.js`.'
checks:
  - name: tsconfig now points outDir at build
    run: cd /home/learner/lab/running-typescript/build-me && grep -Eq 'outDir.*build' tsconfig.json && echo ok
    expect: ok
  - name: A fresh build writes JavaScript under build/
    run: cd /home/learner/lab/running-typescript/build-me && rm -rf build && tsc && test -f build/index.js && test -f build/math.js && echo ok
    expect: ok
solution: |
  cd ~/lab/running-typescript/build-me
  # change "outDir": "dist" to "outDir": "build"
  sed -i 's/"outDir": *"dist"/"outDir": "build"/' tsconfig.json
  rm -rf build
  tsc
  test -f build/index.js && echo "output moved to build/"
```
