---
id: monorepo-pitfalls
title: "Monorepo pitfalls"
summary: "A project graph has a handful of failure modes that look baffling until you know them: a circular reference the compiler refuses outright, a missing reference that leaves a dependency unbuilt, and a stale `.tsbuildinfo` that reports a project up to date when its output is gone. This lesson reproduces each one with the real error — `TS6202` for a cycle, `TS2307` for an unbuilt dependency — shows the up-to-date trap where `tsc -b` skips a project whose output you deleted, recovers with `--force` and `--clean`, and turns on `declarationMap` so jumping to a symbol lands in the source instead of the declaration."
minutes: 25
objectives:
  - "Recognize `TS6202` and break a circular reference"
  - "Diagnose `TS2307` from a missing reference that left a dependency unbuilt"
  - "Explain the stale-`.tsbuildinfo` trap and recover with `--force` or `--clean`"
  - "Turn on `declarationMap` so cross-project navigation reaches the source"
  - "Keep a monorepo's build state honest day to day"
sources:
  - title: "TypeScript Handbook: Project References — Caveats"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html#caveats-for-project-references
  - title: "TSConfig Reference: declarationMap"
    url: https://www.typescriptlang.org/tsconfig/#declarationMap
resources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
    kind: reference
    note: "The chapter whose caveats this lesson turns into reproductions: references form a graph with no cycles, a dependency must be built before its dependents, and declaration maps are what make cross-project go-to-definition land in source."
  - title: "TSConfig Reference: tsBuildInfoFile"
    url: https://www.typescriptlang.org/tsconfig/#tsBuildInfoFile
    kind: reference
    note: "Where the incremental state lives. When a build looks stale or wrong, this file is what `--clean` removes and `--force` ignores; knowing it exists is half of diagnosing the up-to-date trap."
---

## The graph must not have a cycle

References form a directed graph, and the compiler requires it to be acyclic — `a` may depend on `b`, but then `b` may not depend back on `a`. Build two composite projects that reference each other and the compiler refuses before it compiles anything:

```console runnable
$ mkdir -p ~/lab/project-references-and-monorepos/pitfalls/a/src ~/lab/project-references-and-monorepos/pitfalls/b/src

$ cd ~/lab/project-references-and-monorepos/pitfalls

$ cat > a/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "references": [{ "path": "../b" }],
  "include": ["src"]
}
EOF

$ cat > b/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "references": [{ "path": "../a" }],
  "include": ["src"]
}
EOF

$ echo 'export const a = 1' > a/src/index.ts

$ echo 'export const b = 2' > b/src/index.ts

$ tsc -b a
error TS6202: Project references may not form a circular graph. Cycle detected: /home/learner/lab/project-references-and-monorepos/pitfalls/a/tsconfig.json
/home/learner/lab/project-references-and-monorepos/pitfalls/b/tsconfig.json
```

`TS6202` lists the two projects in the cycle. There is no flag that allows it — a cycle means there is no order to build in, so the graph is simply invalid. The fix is always to break the loop: find the shared thing both projects need and pull it down into a third project they both reference, so the dependencies point one way again. Remove one back-edge and the build is fine:

```console runnable
$ cat > b/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "include": ["src"]
}
EOF

$ tsc -b a

$ echo "exit $?"
exit 0
```

Now `a` depends on `b` and `b` depends on nothing — a line, not a loop.

## A missing reference leaves a dependency unbuilt

The opposite mistake: a project imports another's output but forgets to *reference* it. Build mode only builds what the references name, so the dependency never gets built, and its declaration — the file the import needs — is never emitted. Set up an `app` that imports `core` but lists no reference to it, and build only `app`:

```console runnable
$ rm -rf ~/lab/project-references-and-monorepos/pitfalls/miss

$ mkdir -p ~/lab/project-references-and-monorepos/pitfalls/miss/core/src ~/lab/project-references-and-monorepos/pitfalls/miss/app/src

$ cd ~/lab/project-references-and-monorepos/pitfalls/miss

$ cat > core/tsconfig.json <<'EOF'
{ "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
EOF

$ echo 'export const LIMIT = 10' > core/src/index.ts

$ cat > app/tsconfig.json <<'EOF'
{ "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
EOF

$ cat > app/src/index.ts <<'EOF'
import { LIMIT } from "../../core/dist/index.js"
console.log(LIMIT)
EOF

$ tsc -b app
app/src/index.ts(1,19): error TS2307: Cannot find module '../../core/dist/index.js' or its corresponding type declarations.
```

`TS2307` — the module is not found. The import points at `core/dist`, but `core` was never built, so `core/dist` does not exist and there is nothing to resolve. The error reads like a resolution problem, and it is one, but the *cause* is the missing reference: with no `references` entry, `tsc -b app` had no reason to build `core` first. Add the reference and build mode builds `core` before `app`, so the output the import needs is there:

```console runnable
$ cat > app/tsconfig.json <<'EOF'
{ "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "references": [{ "path": "../core" }], "include": ["src"] }
EOF

$ tsc -b app

$ node app/dist/index.js
10
```

The lesson: when a cross-project import reports `TS2307` in a monorepo, check the `references` before you doubt the import path. A dependency that is not referenced is a dependency that never gets built.

```quiz
id: mp-ts2307
question: "`tsc -b app` reports `TS2307: Cannot find module '../../core/dist/index.js'`, and `core`'s source is clearly there. What is the likely cause?"
options:
  - text: "`app`'s tsconfig does not list `core` in `references`, so build mode never built `core` and its `dist` does not exist"
    correct: true
  - "`core` has a syntax error that stopped it compiling"
  - "The import must use a `.ts` extension, not `.js`"
  - "`node_modules` is missing and needs reinstalling"
explain: "Build mode only builds the projects a reference names. Without a `references` entry for `core`, `tsc -b app` does not build `core`, so `core/dist` — the output the import resolves to — is never produced, and the import fails with `TS2307`. Adding the reference makes build mode build `core` first."
```

## The up-to-date trap

Incremental builds trust the `.tsbuildinfo`: if the recorded inputs are older than the outputs, the project is skipped. That is almost always right — but it trusts the record, not the disk. Delete an emitted file by hand and leave the `.tsbuildinfo`, and the build still thinks the project is done. Build a project, remove its JavaScript output, and run `tsc -b` again:

```console runnable
$ rm -rf ~/lab/project-references-and-monorepos/pitfalls/stale

$ mkdir -p ~/lab/project-references-and-monorepos/pitfalls/stale/src

$ cd ~/lab/project-references-and-monorepos/pitfalls/stale

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
EOF

$ echo 'export const x = 1' > src/index.ts

$ tsc -b

$ rm dist/index.js

$ tsc -b --verbose
```
```text
10:40:02 AM - Projects in this build:
    * tsconfig.json

10:40:02 AM - Project 'tsconfig.json' is up to date because newest input 'src/index.ts' is older than output 'tsconfig.tsbuildinfo'
```

The compiler says "up to date" and emits nothing — but `dist/index.js` is gone:

```console runnable
$ ls dist
```
```text
index.d.ts
```

Only the declaration is left; the JavaScript never came back, because the `.tsbuildinfo` still claimed the project was built. This is the up-to-date trap, and it is why a build that "succeeds" but produces wrong or missing output is usually a stale-state problem, not a code problem. The recovery is to ignore or discard the incremental state. `--force` rebuilds regardless of what the `.tsbuildinfo` says:

```console runnable
$ tsc -b --force

$ ls dist
```
```text
index.d.ts
index.js
```

`--clean` is the heavier hammer — it deletes all outputs and the `.tsbuildinfo`, so the next plain build starts fresh. Reach for `--force` when a single build looks wrong, and `--clean` when you want to wipe the incremental state entirely, such as after switching branches leaves a `.tsbuildinfo` that describes a different tree.

## declarationMap: navigating to source

One setting is worth turning on in every composite project: `declarationMap`. Because a project is consumed through its `.d.ts`, "go to definition" on a symbol from another project lands in that declaration file by default — the generated `.d.ts`, not the code you wrote. A declaration map connects the `.d.ts` back to the source, so the jump reaches the real `.ts`. Turning it on emits a `.d.ts.map` beside each declaration:

```console runnable
$ rm -rf ~/lab/project-references-and-monorepos/pitfalls/dmap

$ mkdir -p ~/lab/project-references-and-monorepos/pitfalls/dmap/src

$ cd ~/lab/project-references-and-monorepos/pitfalls/dmap

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "composite": true, "declarationMap": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
EOF

$ echo 'export const hi = "there"' > src/index.ts

$ tsc -b

$ ls dist
```
```text
index.d.ts
index.d.ts.map
index.js
```

The `index.d.ts.map` is what an editor follows to take you from a use of `hi` in another package straight to `src/index.ts` in `dmap`, not to the generated `index.d.ts`. It costs a small file per module and makes cross-project navigation behave the way single-project navigation does. In a monorepo where you are constantly jumping between packages, it is worth the bytes — put it in the shared base so every package gets it.

```mistakes
- **Letting two projects reference each other.** A cycle is `TS6202` and there is no override. Break it by moving the shared code into a third project both depend on, so dependencies point one way.
- **Reading `TS2307` as only an import-path problem.** In a monorepo it usually means the dependency was never built because nothing referenced it. Check the `references` array before the import string.
- **Trusting a build that looks up to date after deleting output by hand.** The `.tsbuildinfo` records the build, not the disk. If you removed or corrupted an output, `tsc -b` will still skip the project — recover with `--force` or `--clean`.
- **Leaving `declarationMap` off in a monorepo.** Without it, cross-project go-to-definition lands in the generated `.d.ts` instead of the source. Turn it on in the base config so every package navigates to real code.
```

## Practice

```task
id: mp-break-cycle
title: Break a circular reference
goal: |
  Work in `~/lab/project-references-and-monorepos/cycle-task`. The setup has already written two composite projects, `alpha` and `beta`, that reference each other — a cycle. Running `tsc --build alpha` fails with `TS6202`.

  Break the cycle so the build succeeds: `alpha` may keep its reference to `beta`, but `beta` must no longer reference `alpha`. After your fix, `tsc --build alpha` must exit cleanly.
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/cycle-task/alpha/src /home/learner/lab/project-references-and-monorepos/cycle-task/beta/src
  cat > /home/learner/lab/project-references-and-monorepos/cycle-task/alpha/tsconfig.json <<'EOF'
  { "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "references": [{ "path": "../beta" }], "include": ["src"] }
  EOF
  cat > /home/learner/lab/project-references-and-monorepos/cycle-task/beta/tsconfig.json <<'EOF'
  { "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "references": [{ "path": "../alpha" }], "include": ["src"] }
  EOF
  echo 'export const alpha = 1' > /home/learner/lab/project-references-and-monorepos/cycle-task/alpha/src/index.ts
  echo 'export const beta = 2' > /home/learner/lab/project-references-and-monorepos/cycle-task/beta/src/index.ts
hints:
  - "`TS6202` is a cycle: `alpha` → `beta` → `alpha`. Remove `beta`'s reference to `alpha`."
  - "Rewrite `beta/tsconfig.json` so its `references` is empty or absent."
  - "Then `tsc --build alpha` builds `beta` first, then `alpha`."
checks:
  - name: beta no longer references alpha
    run: cd /home/learner/lab/project-references-and-monorepos/cycle-task && node -e "const r=(require('./beta/tsconfig.json').references)||[]; console.log(!r.some(x=>x.path==='../alpha'))"
    expect: 'true'
  - name: The build succeeds with the cycle broken
    run: cd /home/learner/lab/project-references-and-monorepos/cycle-task && tsc --build alpha --force && echo ok
    expect: ok
solution: |
  cd ~/lab/project-references-and-monorepos/cycle-task
  cat > beta/tsconfig.json <<'EOF'
  { "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
  EOF
  tsc --build alpha --force
```

```task
id: mp-force-recover
title: Recover from a stale build
goal: |
  Work in `~/lab/project-references-and-monorepos/stale-task`. The setup built a composite project, then deleted its `dist/index.js` by hand while leaving the `.tsbuildinfo`. A plain `tsc --build` now reports the project up to date and will not restore the missing file.

  Rebuild it anyway so `dist/index.js` comes back and `node dist/index.js` prints `42`. Use the flag that ignores the incremental state.
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/stale-task/src
  cat > /home/learner/lab/project-references-and-monorepos/stale-task/tsconfig.json <<'EOF'
  { "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
  EOF
  echo 'console.log(42)' > /home/learner/lab/project-references-and-monorepos/stale-task/src/index.ts
  cd /home/learner/lab/project-references-and-monorepos/stale-task && tsc --build >/dev/null 2>&1 && rm -f dist/index.js
hints:
  - "A plain `tsc --build` sees the `.tsbuildinfo` and skips the project — it will not notice the deleted output."
  - "`tsc --build --force` rebuilds regardless of the incremental state."
  - "`--clean` then `--build` would also work, by wiping the state first."
checks:
  - name: The output is restored and runs
    run: cd /home/learner/lab/project-references-and-monorepos/stale-task && tsc --build --force && node dist/index.js
    expect: '42'
solution: |
  cd ~/lab/project-references-and-monorepos/stale-task
  tsc --build --force
  node dist/index.js
```
