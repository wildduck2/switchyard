---
id: build-mode
title: "Build mode"
summary: "`tsc --build` is a different mode from an ordinary compile: it reads a project's references, builds every dependency that is out of date in the right order, and skips the ones that are already current by consulting their `.tsbuildinfo`. This lesson builds a graph through a root solution config that references every project, watches the order and the up-to-date decisions with `--verbose`, previews work with `--dry`, deletes outputs with `--clean`, rebuilds unconditionally with `--force`, and contrasts build mode with a plain `tsc -p` that does none of this."
minutes: 25
objectives:
  - "Run `tsc --build` and explain how it differs from `tsc -p`"
  - "Use a root solution `tsconfig.json` that references every project"
  - "Read build order and up-to-date decisions with `--verbose`"
  - "Preview, clean, and force a build with `--dry`, `--clean`, and `--force`"
  - "Explain how `.tsbuildinfo` makes a second build incremental"
sources:
  - title: "TypeScript Handbook: Project References — Build Mode"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html#build-mode-for-typescript
  - title: "TSConfig Reference: tsBuildInfoFile"
    url: https://www.typescriptlang.org/tsconfig/#tsBuildInfoFile
resources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
    kind: reference
    note: "The chapter that introduces build mode, the solution-style root config, and the `--build` flags. The reference for everything this lesson runs."
  - title: "TSConfig Reference: incremental"
    url: https://www.typescriptlang.org/tsconfig/#incremental
    kind: reference
    note: "The option, implied by `composite`, that makes the compiler save a `.tsbuildinfo`. Build mode reads that file to decide which projects are already up to date and can be skipped."
---

## A build orchestrator, not just a compiler

An ordinary `tsc -p tsconfig.json` compiles one project: it reads the files, checks them, emits output, and stops. It does not look at `references`. Build mode is different — the compiler's own help says it plainly:

```console runnable
$ tsc --build --help
```
```text
BUILD OPTIONS

Using --build, -b will make tsc behave more like a build orchestrator than a
compiler. This is used to trigger building composite projects which you can
learn more about at https://aka.ms/tsc-composite-builds
```

An **orchestrator** does three things a plain compile does not: it reads a project's references and builds its dependencies first, it builds them in dependency order, and it skips any project whose `.tsbuildinfo` shows it is already up to date. You reach for it whenever a project has references — which, in a monorepo, is every project.

## A root that references everything

Building one project at a time (`tsc -b packages/app`) works, but in a repo with several top-level projects you want a single command that builds the whole thing. The convention is a **solution** config at the repo root: a `tsconfig.json` that compiles nothing itself (`"files": []`) and only lists references to every project.

Set up a two-project repo and give it a root solution config:

```console runnable
$ mkdir -p ~/lab/project-references-and-monorepos/build/packages/core/src ~/lab/project-references-and-monorepos/build/packages/app/src

$ cd ~/lab/project-references-and-monorepos/build

$ cat > packages/core/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "include": ["src"]
}
EOF

$ echo 'export const version = "1.0.0"' > packages/core/src/index.ts

$ cat > packages/app/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "references": [{ "path": "../core" }],
  "include": ["src"]
}
EOF

$ cat > packages/app/src/index.ts <<'EOF'
import { version } from "../../core/dist/index.js"

console.log(version)
EOF

$ cat > tsconfig.json <<'EOF'
{
  "files": [],
  "references": [
    { "path": "./packages/core" },
    { "path": "./packages/app" }
  ]
}
EOF
```

Now a single `tsc -b` at the root builds everything. The order of the references does not have to be correct — the compiler sorts by the actual dependency graph — but listing them all is what lets one command reach the whole repo.

## Watching the order with --verbose

A plain build is silent, which hides what it decided. `--verbose` narrates every step: the projects in the build, why each is out of date, and when each is built.

```console runnable
$ tsc -b --verbose
```
```text
6:14:12 PM - Projects in this build:
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

6:14:12 PM - Project 'packages/core/tsconfig.json' is out of date because output file 'packages/core/tsconfig.tsbuildinfo' does not exist

6:14:12 PM - Building project 'packages/core/tsconfig.json'...

6:14:12 PM - Project 'packages/app/tsconfig.json' is out of date because output file 'packages/app/tsconfig.tsbuildinfo' does not exist

6:14:12 PM - Building project 'packages/app/tsconfig.json'...
```

Read it top to bottom. The build contains three projects — `core`, `app`, and the root solution. `core` is out of date "because output file … does not exist" (nothing has been built yet), so it builds first. Then `app`, which references `core`, builds. The root solution has no files of its own, so there is nothing to build for it. The app runs:

```console runnable
$ node packages/app/dist/index.js
1.0.0
```

## The second build skips everything

Run the same command again and `--verbose` tells a different story:

```console runnable
$ tsc -b --verbose
```
```text
6:14:20 PM - Projects in this build:
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

6:14:20 PM - Project 'packages/core/tsconfig.json' is up to date because newest input 'packages/core/src/index.ts' is older than output 'packages/core/tsconfig.tsbuildinfo'

6:14:20 PM - Project 'packages/app/tsconfig.json' is up to date because newest input 'packages/app/src/index.ts' is older than output 'packages/app/dist/index.js'
```

Nothing was built. Each project is "up to date because newest input … is older than output …" — the compiler compared the timestamps of the project's sources against its `.tsbuildinfo` and its emitted files, found the outputs newer, and skipped the work. That comparison is what `composite` bought you: the `.tsbuildinfo` records the inputs so build mode can answer "has anything changed?" without re-checking the code. Edit one file in `core` and only `core` and `app` rebuild; edit nothing and the whole build is a timestamp check.

```quiz
id: bm-up-to-date
question: "On a second `tsc -b` with no edits, how does the compiler decide to skip a project?"
options:
  - text: "It reads the project's `.tsbuildinfo` and compares its inputs' timestamps against the outputs; if the outputs are newer, the project is up to date and skipped"
    correct: true
  - "It re-type-checks the project and skips emitting if there are no errors"
  - "It always rebuilds every project listed in the solution config"
  - "It skips any project whose `dist` folder exists, regardless of edits"
explain: "Build mode is incremental through `.tsbuildinfo`, which `composite` makes the compiler write. A second build compares the recorded inputs against the emitted outputs by timestamp; when nothing is newer than the outputs, the project is skipped without re-checking. It does not merely check that `dist` exists."
```

## Preview, clean, and force

Three more build-mode flags round out the day-to-day:

`--dry` shows what a build *would* do without doing it — useful before a big rebuild:

```console runnable
$ tsc -b --dry
```
```text
6:14:28 PM - Project '/home/learner/lab/project-references-and-monorepos/build/packages/core/tsconfig.json' is up to date
6:14:28 PM - Project '/home/learner/lab/project-references-and-monorepos/build/packages/app/tsconfig.json' is up to date
```

`--clean` deletes every output the build produced — the `dist` folders and the `.tsbuildinfo` files — and leaves the source untouched:

```console runnable
$ tsc -b --clean

$ find packages -name '*.js' -o -name '*.tsbuildinfo' | sort
```

The `find` printed nothing: the outputs are gone. `--force` rebuilds every project from scratch, ignoring the up-to-date check — the thing to reach for when you suspect the incremental state is wrong:

```console runnable
$ tsc -b --force --verbose
```
```text
6:14:35 PM - Projects in this build:
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

6:14:35 PM - Project 'packages/core/tsconfig.json' is being forcibly rebuilt

6:14:35 PM - Project 'packages/app/tsconfig.json' is being forcibly rebuilt
```

There is also `--watch` (`-w`), which builds once and then stays running, rebuilding the affected projects whenever a source file changes:

```console
$ tsc -b --watch
6:14:52 PM - Starting compilation in watch mode...

6:14:52 PM - Found 0 errors. Watching for file changes.
```

It holds the terminal open until you stop it with `Ctrl-C`; the module [[building-and-bundling]] uses watch mode as part of a real edit loop.

## Build mode versus a plain compile

It is worth seeing the difference directly. A plain `tsc -p` compiles one project and does **not** build its dependencies. With `core` already built, it works — `app`'s import resolves to the existing declaration:

```console runnable
$ tsc -b

$ tsc -p packages/app

$ echo "exit $?"
exit 0
```

But `tsc -p` only succeeded because `core`'s output happened to be there. Delete it and the plain compile has no way to produce it:

```console runnable
$ tsc -b --clean

$ tsc -p packages/app
packages/app/src/index.ts(1,25): error TS2307: Cannot find module '../../core/dist/index.js' or its corresponding type declarations.
```

`TS2307` — the module is not found, because `core`'s `dist` no longer exists and `tsc -p` will not build it. Build mode, pointed at the same project, builds `core` first and the error never happens. That is the whole reason build mode exists: in a referenced codebase, you build with `tsc -b`, not `tsc -p`.

```mistakes
- **Building a referenced project with `tsc -p`.** A plain compile ignores `references` and never builds dependencies. In a monorepo the build command is `tsc -b` (or `tsc --build`).
- **Expecting the root solution config to compile files.** A solution config sets `"files": []` and only lists references. It is an entry point for one command to reach every project, not a project that emits anything itself.
- **Reaching for `--force` to fix a normal build.** Most of the time the incremental state is correct and `--force` just wastes time. Use it only when you suspect a stale `.tsbuildinfo`; the next lesson's pitfalls show when that happens.
- **Thinking a silent build did nothing.** A clean `tsc -b` prints nothing on success. Add `--verbose` when you want to see what it built and why, or `--dry` to preview without building.
```

## Practice

```task
id: bm-solution-config
title: Build a repo through a root solution config
goal: |
  Work in `~/lab/project-references-and-monorepos/build-task`. There are two composite projects: `packages/data` whose `src/index.ts` exports `const COUNT = 3`, and `packages/report` which references `packages/data`, imports `COUNT` from `../../data/dist/index.js`, and prints it. Write a root `tsconfig.json` solution config (`"files": []`) that references both projects.

  Build the whole repo with a single `tsc --build` at the root, then run `node packages/report/dist/index.js`. It must print:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/build-task/packages/data/src /home/learner/lab/project-references-and-monorepos/build-task/packages/report/src
hints:
  - "The root `tsconfig.json` has `\"files\": []` and a `references` array listing `./packages/data` and `./packages/report`."
  - "Both `data` and `report` set `\"composite\": true`; `report` also references `../data`."
  - "Run `tsc --build` (no path) at the repo root so the solution config drives it."
checks:
  - name: A root solution config references both projects
    run: cd /home/learner/lab/project-references-and-monorepos/build-task && node -e "const c=require('./tsconfig.json'); const p=c.references.map(r=>r.path).sort(); console.log(Array.isArray(c.files)&&c.files.length===0&&p.join(',')==='./packages/data,./packages/report')"
    expect: 'true'
  - name: One root build produces both outputs
    run: cd /home/learner/lab/project-references-and-monorepos/build-task && tsc --build && test -f packages/data/dist/index.js && test -f packages/report/dist/index.js && echo ok
    expect: ok
  - name: The report runs and reads its dependency
    run: cd /home/learner/lab/project-references-and-monorepos/build-task && node packages/report/dist/index.js
    expect: '3'
solution: |
  cd ~/lab/project-references-and-monorepos/build-task
  cat > packages/data/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "include": ["src"]
  }
  EOF
  echo 'export const COUNT = 3' > packages/data/src/index.ts
  cat > packages/report/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "references": [{ "path": "../data" }],
    "include": ["src"]
  }
  EOF
  cat > packages/report/src/index.ts <<'EOF'
  import { COUNT } from "../../data/dist/index.js"

  console.log(COUNT)
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "files": [],
    "references": [
      { "path": "./packages/data" },
      { "path": "./packages/report" }
    ]
  }
  EOF
  tsc --build
  node packages/report/dist/index.js
```

```task
id: bm-clean-rebuild
title: Clean and rebuild
goal: |
  Still in `~/lab/project-references-and-monorepos/build-task`, delete every build output with `tsc --build --clean`, confirm the `dist` folders and `.tsbuildinfo` files are gone, then rebuild with `tsc --build`. The source must be untouched and the final build must produce the outputs again.

  After the clean-and-rebuild, `node packages/report/dist/index.js` must again print `3`.
hints:
  - "`tsc --build --clean` removes outputs; the `src` files stay."
  - "After cleaning, `find packages -name '*.tsbuildinfo'` finds nothing until you rebuild."
  - "Rebuild with a plain `tsc --build` at the root."
checks:
  - name: A clean leaves no build info behind
    run: cd /home/learner/lab/project-references-and-monorepos/build-task && tsc --build --clean && test -z "$(find packages -name '*.tsbuildinfo')" && echo clean
    expect: clean
  - name: Rebuilding restores the output and it runs
    run: cd /home/learner/lab/project-references-and-monorepos/build-task && tsc --build && node packages/report/dist/index.js
    expect: '3'
solution: |
  cd ~/lab/project-references-and-monorepos/build-task
  tsc --build --clean
  find packages -name '*.tsbuildinfo'
  tsc --build
  node packages/report/dist/index.js
```
