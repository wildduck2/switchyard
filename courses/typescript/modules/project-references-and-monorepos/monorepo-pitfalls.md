---
id: monorepo-pitfalls
title: "Monorepo pitfalls"
summary: "A project graph has a few failure modes that look baffling until you know them. A circular reference makes the compiler refuse to build, a missing reference leaves a dependency unbuilt, and a stale `.tsbuildinfo` reports a project up to date when its output is gone. This lesson reproduces each one with the real error, `TS6202` for a cycle and `TS2307` for an unbuilt dependency. It shows the trap where `tsc -b` skips a project whose output you deleted, recovers with `--force` and `--clean`, and turns on `declarationMap` so that jumping to a symbol lands in the source instead of the declaration."
minutes: 25
objectives:
  - "Recognize `TS6202` and break a circular reference"
  - "Diagnose `TS2307` from a missing reference that left a dependency unbuilt"
  - "Explain the trap of a stale `.tsbuildinfo` and recover with `--force` or `--clean`"
  - "Turn on `declarationMap` so that navigation across projects reaches the source"
  - "Keep the build state of a monorepo honest from day to day"
sources:
  - title: "TypeScript Handbook: Caveats for Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html#caveats-for-project-references
  - title: "TSConfig Reference: declarationMap"
    url: https://www.typescriptlang.org/tsconfig/#declarationMap
resources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
    kind: reference
    note: "The chapter whose caveats this lesson reproduces. References form a graph with no cycles, a dependency must be built before the projects that use it, and declaration maps let go to definition land in the source across projects."
  - title: "TSConfig Reference: tsBuildInfoFile"
    url: https://www.typescriptlang.org/tsconfig/#tsBuildInfoFile
    kind: reference
    note: "Where the incremental state lives. When a build looks stale or wrong, this is the file that `--clean` removes and `--force` ignores, and knowing that it exists is half of diagnosing the trap."
---

## The graph must not have a cycle

References form a directed graph, and the compiler requires it to have no cycles. `a` may depend on `b`, but then `b` may not depend back on `a`. Build two composite projects that reference each other, and the compiler refuses before it compiles anything.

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

The commands before `tsc -b a` print nothing. `TS6202` names the configs in the cycle, the first one after `Cycle detected:` and the second on the next line, and `tsc` exits with status 4. No flag allows a cycle, because a cycle leaves no order to build in, so the graph is invalid. The fix is always to break the loop. Find the shared code that both projects need, and pull it down into a third project that they both reference, so that the dependencies point one way again. Remove the reference from `b` back to `a`, and the build works.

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

`tsc -b a` prints nothing, and `echo` shows that it exited with 0. Now `a` depends on `b`, and `b` depends on nothing, a line instead of a loop.

## A missing reference leaves a dependency unbuilt

The opposite mistake is a project that imports the output of another but forgets to reference it. Build mode builds only what the references name, so the dependency never gets built, and its declaration, the file that the import needs, is never emitted. Set up an `app` that imports `core` but lists no reference to it, and build only `app`.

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
app/src/index.ts(1,23): error TS2307: Cannot find module '../../core/dist/index.js' or its corresponding type declarations.
```

`(1,23)` is line 1, column 23, where the quoted path of the import starts. `TS2307` means that the module is not found. The import points at `core/dist`, but `core` was never built, so `core/dist` does not exist and there is nothing to resolve. The error reads like a resolution problem, and it is one, but the cause is the missing reference. With no `references` entry, `tsc -b app` had no reason to build `core` first. Add the reference, and build mode builds `core` before `app`, so the output that the import needs is there.

```console runnable
$ cat > app/tsconfig.json <<'EOF'
{ "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "references": [{ "path": "../core" }], "include": ["src"] }
EOF

$ tsc -b app

$ node app/dist/index.js
10
```

The build prints nothing this time, and the app prints `10`. So when an import across projects reports `TS2307` in a monorepo, check the `references` before you doubt the import path. A dependency that is not referenced never gets built.

```quiz
id: mp-ts2307
question: "`tsc -b app` reports `TS2307: Cannot find module '../../core/dist/index.js'`, and the source of `core` is there. What is the likely cause?"
options:
  - text: "The tsconfig of `app` does not list `core` in `references`, because then build mode never builds `core` and its `dist` does not exist"
    correct: true
  - "`core` has a syntax error, because a syntax error stops `tsc` from finding a module"
  - "The import must use a `.ts` extension, because `.js` paths never resolve"
  - "`node_modules` is missing, because relative imports resolve through it"
explain: "Build mode builds only the projects that a reference names. Without a `references` entry for `core`, `tsc -b app` does not build `core`, so `core/dist`, the output that the import resolves to, is never produced, and the import fails with `TS2307`. Adding the reference makes build mode build `core` first."
```

## The up-to-date trap

Incremental builds trust the `.tsbuildinfo`. If the recorded inputs are older than the outputs, the project is skipped. That is almost always right, but it trusts the record, not the disk. Delete an emitted file by hand and leave the `.tsbuildinfo`, and the build still thinks that the project is done. Build a project, remove its JavaScript output, and run `tsc -b` again.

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
10:40:02 AM - Projects in this build:
    * tsconfig.json

10:40:02 AM - Project 'tsconfig.json' is up to date because newest input 'src/index.ts' is older than output 'tsconfig.tsbuildinfo'
```

The first build and the `rm` print nothing. The compiler compares the time of the newest source file with the time of the `.tsbuildinfo`, says that the project is up to date and emits nothing, but `dist/index.js` is gone.

```console runnable
$ ls dist
index.d.ts
```

Only the declaration is left. The JavaScript never came back, because the `.tsbuildinfo` still claimed that the project was built. This is the up-to-date trap, and it is why a build that succeeds but leaves wrong or missing output is usually a problem of stale state, not of code. The recovery is to ignore or discard the incremental state. `--force` rebuilds whatever the `.tsbuildinfo` says.

```console runnable
$ tsc -b --force

$ ls dist
index.d.ts
index.js
```

`--force` prints nothing, and `index.js` is back. `--clean` goes further. It deletes the emitted files and the `.tsbuildinfo` and leaves the empty `dist` folder, so the next plain build starts from nothing. Reach for `--force` when a single build looks wrong, and for `--clean` when you want to drop the incremental state completely, such as after another tool wrote into the output folders.

## declarationMap: navigating to source

One setting is worth turning on in every composite project, `declarationMap`. A project that uses another one reads its `.d.ts`, so without a map, go to definition on a symbol from the other project can land in that generated declaration file instead of the code that you wrote. A declaration map links each position in the `.d.ts` back to the source, so the jump reaches the real `.ts`. Turning it on emits a `.d.ts.map` beside each declaration.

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
index.d.ts
index.d.ts.map
index.js
```

The build prints nothing, and `dist` now holds the map next to the declaration. The `index.d.ts.map` is what an editor follows to take you from a use of `hi` in another package straight to `src/index.ts` in `dmap`, not to the generated `index.d.ts`. It costs one small file per module and makes navigation across projects behave like navigation inside one project. In a monorepo where you jump between packages all day, it is worth the bytes, so put it in the shared base, and every package gets it.

```mistakes
- **Letting two projects reference each other.** A cycle fails with `TS6202`, and nothing overrides it. Break it by moving the shared code into a third project that both depend on, so that the dependencies point one way.
- **Reading `TS2307` as only a problem with the import path.** In a monorepo, it usually means that the dependency was never built, because nothing referenced it. Check the `references` array before the import string.
- **Trusting a build that looks up to date after deleting output by hand.** The `.tsbuildinfo` records the build, not the disk. If you removed or changed an output, `tsc -b` still skips the project. Recover with `--force` or `--clean`.
- **Leaving `declarationMap` off in a monorepo.** Without it, go to definition across projects can land in the generated `.d.ts` instead of the source. Turn it on in the base config, so that every package navigates to real code.
```

## Practice

```task
id: mp-break-cycle
title: Break a circular reference
goal: |
  Work in `~/lab/project-references-and-monorepos/cycle-task`. The setup wrote two composite projects, `alpha` and `beta`, that reference each other, which is a cycle, so `tsc --build alpha` fails with `TS6202`. Break the cycle so that the build succeeds. `alpha` may keep its reference to `beta`, but `beta` must no longer reference `alpha`.

  One check reads the tsconfig of `beta`, tests that it no longer references `../alpha` and prints `true`. The last runs `tsc --build alpha --force` and prints `ok` only when the build succeeds, so it must print exactly:

  ```
  ok
  ```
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
  - "`TS6202` means a cycle, here from `alpha` to `beta` and back to `alpha`. Remove the reference from `beta` to `alpha`."
  - "Rewrite `beta/tsconfig.json` so that its `references` is empty or absent."
  - "Then `tsc --build alpha` builds `beta` first and `alpha` after it."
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
  Work in `~/lab/project-references-and-monorepos/stale-task`. The setup built a composite project, then deleted its `dist/index.js` by hand and left the `.tsbuildinfo`. A plain `tsc --build` now reports the project up to date and does not restore the missing file. Rebuild it anyway with the flag that ignores the incremental state, so that `dist/index.js` comes back.

  The check runs `tsc --build --force` and then `node dist/index.js`, which must print exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/stale-task/src
  cat > /home/learner/lab/project-references-and-monorepos/stale-task/tsconfig.json <<'EOF'
  { "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" }, "include": ["src"] }
  EOF
  echo 'console.log(42)' > /home/learner/lab/project-references-and-monorepos/stale-task/src/index.ts
  cd /home/learner/lab/project-references-and-monorepos/stale-task && tsc --build >/dev/null 2>&1 && rm -f dist/index.js
hints:
  - "A plain `tsc --build` sees the `.tsbuildinfo` and skips the project, so it does not notice the deleted output."
  - "`tsc --build --force` rebuilds whatever the incremental state says."
  - "Running `tsc --build --clean` and then `tsc --build` also works, because the clean drops the state first."
checks:
  - name: The output is restored and runs
    run: cd /home/learner/lab/project-references-and-monorepos/stale-task && tsc --build --force && node dist/index.js
    expect: '42'
solution: |
  cd ~/lab/project-references-and-monorepos/stale-task
  tsc --build --force
  node dist/index.js
```
