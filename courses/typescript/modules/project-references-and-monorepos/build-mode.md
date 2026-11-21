---
id: build-mode
title: "Build mode"
summary: "`tsc --build` is a different mode from an ordinary compile. It reads the references of a project, builds every dependency that is out of date in the right order and skips the ones that are current by reading their `.tsbuildinfo`. This lesson builds a graph through a root solution config that references every project, watches the order and the up to date decisions with `--verbose`, previews work with `--dry`, deletes outputs with `--clean`, rebuilds every project with `--force`, and compares build mode with a plain `tsc -p`, which does none of this."
minutes: 25
objectives:
  - "Run `tsc --build` and explain how it differs from `tsc -p`"
  - "Use a root solution `tsconfig.json` that references every project"
  - "Read build order and up-to-date decisions with `--verbose`"
  - "Preview, clean and force a build with `--dry`, `--clean` and `--force`"
  - "Explain how `.tsbuildinfo` makes a second build incremental"
sources:
  - title: "TypeScript Handbook: Build Mode for TypeScript"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html#build-mode-for-typescript
  - title: "TSConfig Reference: tsBuildInfoFile"
    url: https://www.typescriptlang.org/tsconfig/#tsBuildInfoFile
resources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
    kind: reference
    note: "The chapter that introduces build mode, the solution config at the root and the `--build` flags. It is the reference for everything that this lesson runs."
  - title: "TSConfig Reference: incremental"
    url: https://www.typescriptlang.org/tsconfig/#incremental
    kind: reference
    note: "The option that makes the compiler save a `.tsbuildinfo`, and `composite` turns it on. Build mode reads that file to decide which projects are already up to date and can be skipped."
---

## A build orchestrator, not only a compiler

An ordinary `tsc -p tsconfig.json` compiles one project. It reads the files, checks them, emits output and stops, and it does not look at `references`. Build mode is different, and the help of the compiler says so. `head -6` keeps the first six lines of the long help text.

```console runnable
$ tsc --build --help | head -6
Version 7.0.2
tsc: The TypeScript Compiler - Version 7.0.2

BUILD OPTIONS

Using --build, -b will make tsc behave more like a build orchestrator than a compiler. This is used to trigger building composite projects which you can learn more about at https://aka.ms/tsc-composite-builds
```

The first two lines give the version of the compiler. After the `BUILD OPTIONS` heading comes one long line that describes the mode, and the full help goes on to list every flag that build mode accepts. An *orchestrator* does three things that a plain compile does not. It reads the references of a project and builds its dependencies first, it builds them in dependency order, and it skips any project whose `.tsbuildinfo` shows that it is already up to date. You reach for it whenever a project has references, and in a monorepo, that is every project.

## A root that references everything

Building one project at a time, such as `tsc -b packages/app`, works. In a repo with several top level projects, though, you want a single command that builds the whole repo. The convention is a *solution* config at the root of the repo, a `tsconfig.json` that compiles nothing itself, with `"files": []`, and only lists references to every project.

Set up a repo with two projects, and give it a root solution config.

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

These commands print nothing. Both projects are composite this time, because the root references both of them. Now a single `tsc -b` at the root builds everything. The order of the references does not have to be correct, because the compiler sorts the projects by the real dependency graph. Listing them all is what lets one command reach the whole repo.

## Watching the order with --verbose

A successful build prints nothing, which hides what it decided. `--verbose` reports every step, the projects in the build, why each one is out of date and when each one is built.

```console runnable
$ tsc -b --verbose
06:14:12 PM - Projects in this build:
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

06:14:12 PM - Project 'packages/core/tsconfig.json' is out of date because output file 'packages/core/tsconfig.tsbuildinfo' does not exist

06:14:12 PM - Building project 'packages/core/tsconfig.json'...

06:14:12 PM - Project 'packages/app/tsconfig.json' is out of date because output file 'packages/app/tsconfig.tsbuildinfo' does not exist

06:14:12 PM - Building project 'packages/app/tsconfig.json'...
```

Read it from the top. Each line starts with the time of your run, so your times will differ. The build contains three projects, `core`, `app` and the root solution. `core` is out of date `because output file 'packages/core/tsconfig.tsbuildinfo' does not exist`, since nothing has been built yet, so it builds first. Then `app`, which references `core`, builds for the same reason. The root solution has no files of its own, so there is nothing to build for it, and no line mentions it after the list. The app runs and prints the version that it imported from `core`.

```console runnable
$ node packages/app/dist/index.js
1.0.0
```

## The second build skips everything

Run the same command again, and `--verbose` tells a different story.

```console runnable
$ tsc -b --verbose
06:14:20 PM - Projects in this build:
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

06:14:20 PM - Project 'packages/core/tsconfig.json' is up to date because newest input 'packages/core/src/index.ts' is older than output 'packages/core/tsconfig.tsbuildinfo'

06:14:20 PM - Project 'packages/app/tsconfig.json' is up to date because newest input 'packages/app/src/index.ts' is older than output 'packages/app/tsconfig.tsbuildinfo'
```

Nothing was built. Each project is up to date `because newest input ... is older than output ...`. The compiler compared the timestamps of the source files of each project with its `.tsbuildinfo`, found the output newer and skipped the work. That comparison is what `composite` gave you. The `.tsbuildinfo` records the inputs, so build mode can tell whether anything changed without checking the code again. Edit a file in `core`, and build mode rebuilds `core`. It checks `app` again only when the declarations of `core` changed. Otherwise, it reports that `app` is up to date with the `.d.ts` files of its dependencies, and only updates its timestamps. Edit nothing, and the whole build is a timestamp check.

```quiz
id: bm-up-to-date
question: "On a second `tsc -b` with no edits, how does the compiler decide to skip a project?"
options:
  - text: "It compares the timestamps of the inputs with the `.tsbuildinfo`, because a project whose output is newer than every input is up to date and skipped"
    correct: true
  - "It type-checks the project again and skips the emit, because no errors means no work"
  - "It rebuilds every project in the solution config, because build mode never skips"
  - "It skips any project whose `dist` folder exists, because the output is already there"
explain: "Build mode is incremental through `.tsbuildinfo`, which `composite` makes the compiler write. A second build compares the recorded inputs with the outputs by timestamp, and when nothing is newer than the outputs, it skips the project without checking it again. It does not only check that `dist` exists."
```

## Preview, clean and force

Three more build mode flags cover the daily work. `--dry` shows what a build would do without doing it, which helps before a big rebuild.

```console runnable
$ tsc -b --dry
06:14:28 PM - Project '/home/learner/lab/project-references-and-monorepos/build/packages/core/tsconfig.json' is up to date

06:14:28 PM - Project '/home/learner/lab/project-references-and-monorepos/build/packages/app/tsconfig.json' is up to date
```

`--dry` names each project by its full path and says that it is up to date. On a repo that needs work, each line says `A non-dry build would build project` instead, followed by the path.

`--clean` deletes every output that the build produced, the files in the `dist` folders and the `.tsbuildinfo` files, and leaves the source alone.

```console runnable
$ tsc -b --clean

$ find packages -name '*.js' -o -name '*.tsbuildinfo' | sort
```

`tsc -b --clean` prints nothing, and so does the `find`, because the outputs are gone. The empty `dist` folders stay. `--force` rebuilds every project, whatever the up to date check says, and it is the tool for when you suspect that the incremental state is wrong.

```console runnable
$ tsc -b --force --verbose
06:14:35 PM - Projects in this build:
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

06:14:35 PM - Project 'packages/core/tsconfig.json' is being forcibly rebuilt

06:14:35 PM - Building project 'packages/core/tsconfig.json'...

06:14:35 PM - Project 'packages/app/tsconfig.json' is being forcibly rebuilt

06:14:35 PM - Building project 'packages/app/tsconfig.json'...
```

Each project gets two lines this time, `is being forcibly rebuilt` and then `Building project`.

There is also `--watch`, or `-w`, which builds once and then keeps running, and rebuilds the affected projects whenever a source file changes.

```console
$ tsc -b --watch
06:14:52 PM - Starting compilation in watch mode...

06:14:52 PM - Found 0 errors. Watching for file changes.
```

It clears the terminal before each report, unless you pass `--preserveWatchOutput`, and it holds the terminal until you stop it with `Ctrl-C`.

## Build mode against a plain compile

The difference is worth seeing directly. A plain `tsc -p` compiles one project and does not build its dependencies. With `core` already built, it works, because the import in `app` resolves to the existing declaration.

```console runnable
$ tsc -b

$ tsc -p packages/app

$ echo "exit $?"
exit 0
```

Both builds print nothing, and `echo` prints `exit 0`. But `tsc -p` succeeded only because the output of `core` was there. Delete it, and the plain compile has no way to produce it.

```console runnable
$ tsc -b --clean

$ tsc -p packages/app
packages/app/src/index.ts(1,25): error TS2307: Cannot find module '../../core/dist/index.js' or its corresponding type declarations.
```

The error is at line 1, column 25 of `packages/app/src/index.ts`, where the import path starts. `TS2307` means that the module is not found, because the `dist` folder of `core` is empty again and `tsc -p` will not build it. Build mode, pointed at the same project, builds `core` first, and the error never happens. That is why build mode exists. In a codebase with references, you build with `tsc -b`, not `tsc -p`.

```mistakes
- **Building a referenced project with `tsc -p`.** A plain compile ignores `references` and never builds dependencies. In a monorepo, the build command is `tsc -b`, or `tsc --build`.
- **Expecting the root solution config to compile files.** A solution config sets `"files": []` and only lists references. It is an entry point that lets one command reach every project, not a project that emits anything itself.
- **Reaching for `--force` to fix a normal build.** Most of the time, the incremental state is correct, and `--force` only wastes time. Use it when you suspect a stale `.tsbuildinfo`, or after you change a config by hand. The last lesson of this module shows when that happens.
- **Thinking that a silent build did nothing.** A clean `tsc -b` prints nothing when it succeeds. Add `--verbose` to see what it built and why, or `--dry` to preview without building.
```

## Practice

```task
id: bm-solution-config
title: Build a repo through a root solution config
goal: |
  Work in `~/lab/project-references-and-monorepos/build-task`. There are two composite projects. `packages/data` has a `src/index.ts` that exports `const COUNT = 3`. `packages/report` references `packages/data`, imports `COUNT` from `../../data/dist/index.js` and prints it. Write a root `tsconfig.json`, a solution config with `"files": []`, that references both projects. Build the whole repo with a single `tsc --build` at the root.

  One check reads the root `tsconfig.json`, tests that `files` is empty and that the references are `./packages/data` and `./packages/report`, and prints `true`. Another builds, tests that both `dist/index.js` files exist and prints `ok`. The last runs `node packages/report/dist/index.js`, which must print exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/build-task/packages/data/src /home/learner/lab/project-references-and-monorepos/build-task/packages/report/src
hints:
  - "The root `tsconfig.json` has `\"files\": []` and a `references` array listing `./packages/data` and `./packages/report`."
  - "Both `data` and `report` set `\"composite\": true`, and `report` also references `../data`."
  - "Run `tsc --build` with no path at the root of the repo, so that the solution config drives it."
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
  Work in `~/lab/project-references-and-monorepos/build-task`, which still holds the repo from the last task. Delete every build output with `tsc --build --clean`, and confirm that the `.js` files and the `.tsbuildinfo` files are gone. Then rebuild with `tsc --build`. The source must stay untouched, and the final build must produce the outputs again.

  One check runs `tsc --build --clean`, tests that no `.tsbuildinfo` file is left and prints `clean`. Another rebuilds and runs `node packages/report/dist/index.js`, which must print exactly:

  ```
  3
  ```
hints:
  - "`tsc --build --clean` removes the outputs, and the `src` files stay."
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
