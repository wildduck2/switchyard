---
id: composite-projects
title: "Composite projects"
summary: "A project reference lets one `tsconfig.json` depend on another, so that the compiler checks a large codebase as a graph of smaller projects instead of one large program. The referenced project must set `composite: true`, which makes it emit declarations and track its inputs, and the project that depends on it lists it in a `references` array. This lesson splits a codebase into a `core` project and an `app` that references it, builds them with `tsc --build`, reads the declaration and the `.tsbuildinfo` that the build produces, and sees the error that the compiler gives when a referenced project is not composite."
minutes: 25
objectives:
  - "Explain what a project reference is and why a large codebase uses them"
  - "Turn on `composite` and say what it forces a project to emit"
  - "Point one project at another with a `references` array"
  - "Build a referenced project with `tsc --build` and read what it emits"
  - "Recognize `TS6306`, the error for referencing a non-composite project"
sources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
  - title: "TSConfig Reference: composite"
    url: https://www.typescriptlang.org/tsconfig/#composite
resources:
  - title: "TSConfig Reference: references"
    url: https://www.typescriptlang.org/tsconfig/#references
    kind: reference
    note: "The field that lists the projects that a project depends on. Each entry is an object with a `path` to the folder or the `tsconfig.json` of the referenced project. Under `tsc --build`, the reference makes the compiler build the dependency first, and it points the checker at the declarations of that project."
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "A composite project emits declarations whether you set this or not, because the projects that reference it type-check against those `.d.ts` files, not the source. It is the reference for what a declaration file is and what it contains."
---

## One codebase, many projects

A single `tsconfig.json` can compile a whole codebase. Point `include` at the source, and the compiler checks every file together. That works until the codebase is large. Then every edit checks everything again, the type checker holds the whole program in memory at once, and there is no way to say that the `cli` depends on `core` but `core` must not reach back into the `cli`. The compiler sees one flat set of files with no boundaries inside it.

*Project references* draw those boundaries. You split the codebase into several projects, each with its own `tsconfig.json`, and a project that depends on another names it in a `references` array. The compiler then treats the codebase as a graph. It builds each project separately, in dependency order, and it checks a project against the emitted declarations of its dependencies, not their source. An edit inside `core` makes only `core` and the projects that reference it build again. The boundary also holds, because a composite project compiles only the files that its own `include` lists, so `core` cannot pull in a source file from another project.

A project here is a folder with a `tsconfig.json`. The smallest useful setup has two of them, a `core` project that exports something and an `app` project that uses it.

## Turning on composite

A project that other projects reference must opt in with `composite: true`. That one setting changes how the project behaves.

- It emits declarations, a `.d.ts` beside every `.js`, because a project that references it type-checks against those files. You get them even without setting `declaration` yourself.
- It is incremental. The compiler writes a `.tsbuildinfo` file that records what it built, so that a later build can tell what is already up to date.
- Every source file that it compiles must match its `include` or `files`. A `.ts` file that the project reaches only through an import fails with `TS6307`, `is not listed within the file list of project`. So the compiler knows the full list of inputs without following imports.

Start with the `core` project. It sets `composite`, and it uses `rootDir` and `outDir` so that the source in `src` compiles to `dist`.

```console runnable
$ mkdir -p ~/lab/project-references-and-monorepos/refs/packages/core/src

$ cd ~/lab/project-references-and-monorepos/refs

$ cat > packages/core/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "composite": true,
    "rootDir": "src",
    "outDir": "dist",
    "module": "nodenext"
  },
  "include": ["src"]
}
EOF

$ cat > packages/core/src/index.ts <<'EOF'
export function greet(name: string): string {
  return `hello, ${name}`
}
EOF
```

These commands print nothing. They make the folders and write the config and the source of `core`.

## Referencing it

Now the `app` project. Its `references` array holds one entry, an object whose `path` points at the `core` folder. Its source imports `greet` by a path that leads to the output of `core`, because one project uses another through what it emits.

```console runnable
$ mkdir -p packages/app/src

$ cat > packages/app/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "module": "nodenext"
  },
  "references": [{ "path": "../core" }],
  "include": ["src"]
}
EOF

$ cat > packages/app/src/index.ts <<'EOF'
import { greet } from "../../core/dist/index.js"

console.log(greet("refs"))
EOF
```

These commands print nothing either. Two things are worth noticing. `app` itself does not set `composite`, because only a project that another project references needs it, and nothing references `app`. The import names `../../core/dist/index.js`, the compiled output, not `../../core/src/index.ts`. When `app` imports from the `dist` folder of `core`, the reference tells the compiler to use the declarations of `core`, and under `tsc --build`, to build `core` first.

## Building the graph

You do not build a referenced project with a plain `tsc`. You use build mode, `tsc --build`, or `tsc -b` for short, pointed at the project that you want. It walks the references, builds each dependency that is out of date and then builds the target.

```console runnable
$ tsc --build packages/app
```

`tsc --build` prints nothing when the build succeeds. List what it produced.

```console runnable
$ find packages -type f | sort
packages/app/dist/index.js
packages/app/src/index.ts
packages/app/tsconfig.json
packages/app/tsconfig.tsbuildinfo
packages/core/dist/index.d.ts
packages/core/dist/index.js
packages/core/src/index.ts
packages/core/tsconfig.json
packages/core/tsconfig.tsbuildinfo
```

`core` was built first, even though you asked for `app`. It emitted `dist/index.js` and `dist/index.d.ts`, and the declaration is there because `core` is composite. `app` has no `.d.ts`, because it is not composite and does not set `declaration`. Both projects have a `tsconfig.tsbuildinfo`, the record that build mode uses to skip work next time. Build mode writes one even for `app`, which does not set `incremental`. The declaration is the file that `app` was type-checked against.

```console runnable
$ cat packages/core/dist/index.d.ts
export declare function greet(name: string): string;
```

That is the whole contract that `app` sees, a function `greet` that takes a `string` and returns a `string`, with no body. `declare` marks it as a declaration only. The output of `core` is real JavaScript, so the built `app` runs.

```console runnable
$ node packages/app/dist/index.js
hello, refs
```

`app` calls `greet("refs")`, and `greet` returns `hello, refs`, which `app` prints.

```quiz
id: cp-composite-emits
question: "What does setting `composite: true` on a project force it to do?"
options:
  - text: "Emit declarations and track its inputs in a `.tsbuildinfo`, because projects that reference it check against its `.d.ts`, and the build must tell when it is up to date"
    correct: true
  - "Bundle its output into a single file, because a reference needs one file"
  - "Skip the type check to compile faster, because the declarations are trusted"
  - "Import from any project without a reference, because composite opens the boundary"
explain: "`composite` makes a project referenceable. It emits a `.d.ts` beside each `.js`, which is the surface that a referencing project checks against. It writes a `.tsbuildinfo`, so that build mode can skip work that is up to date, and it requires every source file to match `include` or `files`. It does not bundle, and it does not weaken checking."
```

## A referenced project must be composite

The reference works only if the project on the other end opted in. Drop `composite` from the config of `core`, and build again.

```console runnable
$ cat > packages/core/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "module": "nodenext"
  },
  "include": ["src"]
}
EOF

$ tsc --build packages/app

$ echo "exit $?"
exit 0
```

There is no error, and the exit status is 0. Build mode decides from timestamps and the `.tsbuildinfo` files what to rebuild. The config of `core` changed, so it rebuilt `core`. It then found `app` up to date against the `.d.ts` that `core` emitted last time, which is still in `dist`, so it never checked the reference again. `--force` makes build mode rebuild every project in the graph, whatever its cache says.

```console runnable
$ tsc --build packages/app --force
packages/app/tsconfig.json(7,18): error TS6306: Referenced project '/home/learner/lab/project-references-and-monorepos/refs/packages/core' must have setting "composite": true.
```

The error points at line 7, column 18 of the config of `app`, the `{` that opens the reference entry. `TS6306` gives the full path of the project that lacks the setting, and says which setting it must have. A project that was never composite fails the same way on a plain `tsc --build`, with no `--force`, because nothing is cached yet. The fix is to add `composite: true` back to `core`, and the rest of this module assumes that every referenced project sets it. Put it back, and the build is clean again.

```console runnable
$ cat > packages/core/tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "composite": true,
    "rootDir": "src",
    "outDir": "dist",
    "module": "nodenext"
  },
  "include": ["src"]
}
EOF

$ tsc --build packages/app

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`. Build mode rebuilt `core`, because its config changed again, and rebuilt `app`, because the last build of `app` ended in an error.

```mistakes
- **Forgetting `composite` on the referenced project.** The project that a reference points at must set `composite: true`, or the build fails with `TS6306`. Build mode can skip that check when its cache says the projects are up to date, so rebuild with `--force` after you change a config by hand. The project that holds the reference does not need `composite` unless something references it in turn.
- **Importing the source of a referenced project instead of its output.** `app` imports `../../core/dist/index.js`, the compiled path, not `../../core/src/index.ts`. A reference connects a project to the declarations of another, which sit beside the output.
- **Building a referenced project with plain `tsc`.** `tsc -p packages/app` does not build dependencies. It reads the declarations of `core` from `dist`, so if `core` was never built, the import fails with `TS2307`, `Cannot find module`. Use `tsc --build`, which builds a graph of projects in order.
- **Importing a `.ts` file from outside the `include` of a composite project.** A composite project compiles only the files that its `include` or `files` lists, and a relative import of a source file in another folder fails with `TS6307`. Reach another project through a reference and its output instead.
```

## Practice

```task
id: cp-two-projects
title: Reference one project from another
goal: |
  Work in `~/lab/project-references-and-monorepos/refs-task`. Build two projects. `packages/math` is a composite project with `composite: true`, `rootDir` set to `src` and `outDir` set to `dist`, and its `src/index.ts` exports `add(a: number, b: number): number`. `packages/calc` references `packages/math`, and its `src/index.ts` imports `add` from `../../math/dist/index.js` and prints `add(2, 3)`. Build with `tsc --build packages/calc`.

  One check builds, tests that `packages/math/dist/index.d.ts` exists and prints `ok`. Another looks for `function add` in that declaration and prints `ok`. The last runs `node packages/calc/dist/index.js`, which must print exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/refs-task/packages/math/src /home/learner/lab/project-references-and-monorepos/refs-task/packages/calc/src
hints:
  - "`packages/math` sets `\"composite\": true` in `compilerOptions`, and `packages/calc` lists `{ \"path\": \"../math\" }` in a `references` array."
  - "`calc` imports from `../../math/dist/index.js`, the output path, not from the source."
  - "Build with `tsc --build packages/calc`, not plain `tsc`, so that `math` is built first."
checks:
  - name: The composite project emits a declaration
    run: cd /home/learner/lab/project-references-and-monorepos/refs-task && tsc --build packages/calc && test -f packages/math/dist/index.d.ts && echo ok
    expect: ok
  - name: The declaration carries add's signature
    run: cd /home/learner/lab/project-references-and-monorepos/refs-task && grep -q 'function add' packages/math/dist/index.d.ts && echo ok
    expect: ok
  - name: calc runs and uses its referenced project
    run: cd /home/learner/lab/project-references-and-monorepos/refs-task && node packages/calc/dist/index.js
    expect: '5'
solution: |
  cd ~/lab/project-references-and-monorepos/refs-task
  cat > packages/math/tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "composite": true,
      "rootDir": "src",
      "outDir": "dist",
      "module": "nodenext"
    },
    "include": ["src"]
  }
  EOF
  cat > packages/math/src/index.ts <<'EOF'
  export function add(a: number, b: number): number {
    return a + b
  }
  EOF
  cat > packages/calc/tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "module": "nodenext"
    },
    "references": [{ "path": "../math" }],
    "include": ["src"]
  }
  EOF
  cat > packages/calc/src/index.ts <<'EOF'
  import { add } from "../../math/dist/index.js"

  console.log(add(2, 3))
  EOF
  tsc --build packages/calc
  node packages/calc/dist/index.js
```

```task
id: cp-composite-required
title: See TS6306 and fix it
goal: |
  Work in `~/lab/project-references-and-monorepos/refs-task`, which still holds the projects from the last task. Remove the `"composite": true` line from `packages/math/tsconfig.json`, then run `tsc --build packages/calc --force` and watch it fail with `TS6306`. A plain `tsc --build` may print nothing, because its cache says that the projects are up to date. Then add `"composite": true` back, so that the build is clean again.

  One check tests that `packages/math/tsconfig.json` sets `"composite": true` again, runs `tsc --build packages/calc --force` and must print exactly:

  ```
  ok
  ```
hints:
  - "Removing `composite` from `math` makes the reference from `calc` invalid, so the build fails with `TS6306`."
  - "Without `--force`, build mode trusts its cache and can skip the check. A failing build exits with status 2, and a clean one exits 0 and prints nothing."
  - "Put `\"composite\": true` back into the `compilerOptions` of `math`."
checks:
  - name: With composite restored, the build is clean
    run: 'cd /home/learner/lab/project-references-and-monorepos/refs-task && grep -q ''"composite": true'' packages/math/tsconfig.json && tsc --build packages/calc --force && echo ok'
    expect: ok
solution: |
  cd ~/lab/project-references-and-monorepos/refs-task
  cat > packages/math/tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "composite": true,
      "rootDir": "src",
      "outDir": "dist",
      "module": "nodenext"
    },
    "include": ["src"]
  }
  EOF
  tsc --build packages/calc --force
```
