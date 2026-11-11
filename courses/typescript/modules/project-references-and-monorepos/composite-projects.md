---
id: composite-projects
title: "Composite projects"
summary: "A project reference lets one `tsconfig.json` depend on another, so the compiler checks a large codebase as a graph of smaller projects instead of one monolith. The referenced project must set `composite: true`, which makes it emit declarations and track its inputs, and the depending project lists it in a `references` array. This lesson splits a codebase into a `core` project and an `app` that references it, turns on `composite`, builds them with `tsc --build`, reads the declaration and `.tsbuildinfo` the build produces, and sees the error the compiler gives when a referenced project is not composite."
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
    note: "The field that lists the projects a project depends on, each as an object with a `path` to the referenced project's folder or `tsconfig.json`. The reference is what makes the compiler build the dependency first and resolve its declarations."
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "A composite project emits declarations whether or not you set this, because the projects that reference it type-check against those `.d.ts` files, never the source. The reference for what a declaration is and what it contains."
---

## One codebase, many projects

A single `tsconfig.json` can compile a whole codebase: point `include` at the source and the compiler checks every file together. That works until the codebase is large. Then every edit re-checks everything, the type-checker holds the entire program in memory at once, and there is no way to say "the `cli` depends on `core`, but `core` must not reach back into the `cli`" — the compiler sees one flat pile of files with no internal boundaries.

**Project references** draw those boundaries. You split the codebase into several projects, each with its own `tsconfig.json`, and a project that depends on another names it in a `references` array. The compiler then treats the codebase as a graph: it builds each project separately, in dependency order, and a project is type-checked against its dependencies' emitted **declarations**, not their source. An edit inside `core` only forces the projects that reference `core` to re-check, and the boundary is enforced — `core` cannot import from a project that is not among its references.

A "project" here is just a directory with a `tsconfig.json`. The smallest useful reference setup is two of them: a `core` project that exports something, and an `app` project that uses it.

## Turning on composite

A project that is going to be *referenced* must opt in with `composite: true`. That one setting changes how the project behaves:

- It **emits declarations** — a `.d.ts` beside every `.js` — because a project that references it type-checks against those files. (You get this even without setting `declaration` yourself.)
- It is **incremental**: the compiler writes a `.tsbuildinfo` file recording what it built, so a later build can tell what is already up to date.
- It must know **every input file up front**, through `include` or `files`, so the compiler can decide whether the project is out of date without scanning the disk.

Here is the `core` project. It sets `composite`, and the standard `rootDir`/`outDir` split so source in `src` compiles to `dist`:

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

## Referencing it

Now the `app` project. Its `references` array holds one entry, an object whose `path` points at the `core` folder. And its source imports `greet` — by a path that resolves to `core`'s *output*, because a referenced project is consumed through what it emits:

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

Two things are worth noticing. `app` itself does not set `composite` — only a project that is *referenced by* another has to, and nothing references `app`. And the import names `../../core/dist/index.js`, the compiled output, not `../../core/src/index.ts`. The reference tells the compiler that when `app` imports from `core`'s `dist`, it should look at `core`'s declarations and, under a build, make sure `core` is built first.

## Building the graph

A referenced project is not built with a plain `tsc`. You use **build mode**, `tsc --build` (short form `tsc -b`), pointed at the project you want. It walks the references, builds each dependency that is out of date, then builds the target:

```console runnable
$ tsc --build packages/app
```

It printed nothing and exited cleanly — a successful build is silent. Look at what it produced:

```console runnable
$ find packages -type f | sort
```
```text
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

`core` was built first, even though you asked for `app`. It emitted `dist/index.js` **and** `dist/index.d.ts` — the declaration is there because `core` is composite. Both projects have a `tsconfig.tsbuildinfo`, the record build mode uses to skip work next time. The declaration is the file `app` was actually type-checked against:

```console runnable
$ cat packages/core/dist/index.d.ts
```
```text
export declare function greet(name: string): string;
```

That is the entire contract `app` sees: a function `greet` taking a `string` and returning a `string`, with no implementation. And because `core`'s output is real JavaScript, the built `app` runs:

```console runnable
$ node packages/app/dist/index.js
hello, refs
```

```quiz
id: cp-composite-emits
question: "What does setting `composite: true` on a project force it to do?"
options:
  - text: "Emit declarations and track its inputs in a `.tsbuildinfo`, so projects that reference it can type-check against its `.d.ts` and the build can tell when it is up to date"
    correct: true
  - "Bundle the project's output into a single file"
  - "Compile the project faster by skipping type-checking"
  - "Allow the project to import from any other project without a reference"
explain: "`composite` makes a project referenceable: it emits a `.d.ts` beside each `.js` (the surface a referencing project checks against), writes a `.tsbuildinfo` so build mode can skip up-to-date work, and requires the input files be known up front. It does not bundle, and it does not weaken checking."
```

## A referenced project must be composite

The reference only works if the project on the other end opted in. Drop `composite` from `core`'s config and the compiler refuses the build:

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
packages/app/tsconfig.json(7,18): error TS6306: Referenced project '/home/learner/lab/project-references-and-monorepos/refs/packages/core' must have setting "composite": true.
```

`TS6306` names the exact project that is missing the setting and points at the `references` entry that mentions it. The fix is to add `composite: true` back to `core` — which is what the rest of this module assumes every referenced project does. Put it back and the build is clean again:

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

```mistakes
- **Forgetting `composite` on the referenced project.** The project you point a reference at must set `composite: true`, or the build fails with `TS6306`. The project doing the referencing does not need it unless something references *it* in turn.
- **Importing a referenced project's source instead of its output.** `app` imports `../../core/dist/index.js`, the compiled path, not `../../core/src/index.ts`. A reference connects a project to another's declarations, which live beside the output.
- **Building a referenced project with plain `tsc`.** `tsc -p app` does not walk references or build dependencies. Use `tsc --build`, which exists precisely to build a graph of projects in order.
- **Leaving `include`/`files` off a composite project.** A composite project must know all its inputs up front. Without `include` or `files` the compiler cannot decide whether it is up to date, and build mode needs that.
```

## Practice

```task
id: cp-two-projects
title: Reference one project from another
goal: |
  Work in `~/lab/project-references-and-monorepos/refs-task`. Build two projects. `packages/math` is a composite project (`composite: true`, `rootDir` `src`, `outDir` `dist`) whose `src/index.ts` exports `add(a: number, b: number): number`. `packages/calc` references `packages/math`, and its `src/index.ts` imports `add` from `../../math/dist/index.js` and prints `add(2, 3)`.

  Build with `tsc --build packages/calc`, then run `node packages/calc/dist/index.js`. It must print:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/refs-task/packages/math/src /home/learner/lab/project-references-and-monorepos/refs-task/packages/calc/src
hints:
  - "`packages/math` sets `\"composite\": true` in `compilerOptions`; `packages/calc` lists `{ \"path\": \"../math\" }` in a `references` array."
  - "`calc` imports from `../../math/dist/index.js` — the output path — not from the source."
  - "Build with `tsc --build packages/calc` (not plain `tsc`), which builds `math` first."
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
  Still in `~/lab/project-references-and-monorepos/refs-task`, open `packages/math/tsconfig.json` and remove the `"composite": true` line, then run `tsc --build packages/calc` and watch it fail with `TS6306`. Confirm the failure, then add `"composite": true` back so the build is clean again.

  The point is to recognize the error a reference to a non-composite project produces, and that restoring `composite` is the fix.
hints:
  - "Removing `composite` from `math` makes the reference from `calc` invalid: `TS6306`."
  - "A failing `tsc --build` exits non-zero; a clean one exits 0 and prints nothing."
  - "Put the `composite` setting back into `math`'s `compilerOptions`, set to `true`."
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
