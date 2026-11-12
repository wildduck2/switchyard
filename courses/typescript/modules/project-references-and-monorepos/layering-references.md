---
id: layering-references
title: "Layering references"
summary: "The shape of a project graph decides how much rebuilds and how much stays cached, so where you draw the boundaries is a performance decision as much as an organizational one. This lesson builds a three-layer graph — a leaf `shared` project, a `core` that depends on it, and an `app` on top — watches `tsc --build` build them in dependency order, edits one layer to see exactly which projects rebuild, and draws out the design rules: keep shared code in small leaf projects, let dependencies flow one way, and split along the lines that change independently."
minutes: 24
objectives:
  - "Build a three-layer project graph and read its build order"
  - "Predict which projects rebuild when one layer changes"
  - "Explain why small leaf projects keep rebuilds and re-checks cheap"
  - "Keep dependencies flowing one way, from leaves up to the app"
  - "Choose project boundaries along the seams that change independently"
sources:
  - title: "TypeScript Handbook: Project References — Structuring for build mode"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html#structuring-for-build-mode
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
resources:
  - title: "TSConfig Reference: composite"
    url: https://www.typescriptlang.org/tsconfig/#composite
    kind: reference
    note: "Every project in a layered graph except the top one is composite, because each is referenced by the layer above it. The reference for the setting that makes a project a buildable, cacheable unit."
  - title: "TSConfig Reference: references"
    url: https://www.typescriptlang.org/tsconfig/#references
    kind: reference
    note: "The array each project uses to name the projects it depends on. In a layered graph these references are the edges — the one-way links from each layer down to the one below it."
---

## Boundaries are a build decision

Once a codebase is a graph of projects, the shape of that graph is not just tidiness — it decides what the compiler has to redo after an edit. Build mode re-checks and re-emits a project when one of its inputs changes, and it re-checks every project that *references* that one, directly or through the chain. So a change low in the graph ripples upward to everything above it, and a change at the top ripples nowhere.

That gives a concrete rule for where to put code. Code that changes often and is used by one place belongs near the top, where a change rebuilds only itself. Code that many projects depend on belongs in a small leaf project that changes rarely, so the frequent edits elsewhere never touch it. The layers are not about neatness; they are about keeping the blast radius of a typical edit small.

## A three-layer graph

Here is the smallest graph that shows a real layering: a `shared` leaf (a branded-id type, the kind of thing every layer needs), a `core` that builds on it, and an `app` on top. Dependencies point one way — `app` → `core` → `shared` — and each lower layer is composite because something references it:

```console runnable
$ mkdir -p ~/lab/project-references-and-monorepos/layers/packages/shared/src ~/lab/project-references-and-monorepos/layers/packages/core/src ~/lab/project-references-and-monorepos/layers/packages/app/src

$ cd ~/lab/project-references-and-monorepos/layers

$ cat > packages/shared/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "include": ["src"]
}
EOF

$ cat > packages/shared/src/index.ts <<'EOF'
export type ID = string & { readonly brand: unique symbol }
EOF

$ cat > packages/core/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "references": [{ "path": "../shared" }],
  "include": ["src"]
}
EOF

$ cat > packages/core/src/index.ts <<'EOF'
import type { ID } from "../../shared/dist/index.js"

export function idOf(s: string): ID {
  return s as ID
}
EOF

$ cat > packages/app/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "references": [{ "path": "../core" }],
  "include": ["src"]
}
EOF

$ cat > packages/app/src/index.ts <<'EOF'
import { idOf } from "../../core/dist/index.js"

console.log(idOf("u_1"))
EOF

$ cat > tsconfig.json <<'EOF'
{
  "files": [],
  "references": [
    { "path": "./packages/shared" },
    { "path": "./packages/core" },
    { "path": "./packages/app" }
  ]
}
EOF
```

Build it with `--verbose` and the order is the graph, bottom first:

```console runnable
$ tsc -b --verbose
```
```text
10:12:01 AM - Projects in this build:
    * packages/shared/tsconfig.json
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

10:12:01 AM - Project 'packages/shared/tsconfig.json' is out of date because output file 'packages/shared/tsconfig.tsbuildinfo' does not exist

10:12:01 AM - Building project 'packages/shared/tsconfig.json'...

10:12:01 AM - Project 'packages/core/tsconfig.json' is out of date because output file 'packages/core/tsconfig.tsbuildinfo' does not exist

10:12:01 AM - Building project 'packages/core/tsconfig.json'...

10:12:02 AM - Project 'packages/app/tsconfig.json' is out of date because output file 'packages/app/tsconfig.tsbuildinfo' does not exist

10:12:02 AM - Building project 'packages/app/tsconfig.json'...
```

`shared` builds, then `core` (which needs `shared`'s declarations), then `app`. The app runs:

```console runnable
$ node packages/app/dist/index.js
u_1
```

## Where a change lands

Now feel the layering. Edit the **top** layer, `app`, and rebuild — only `app` is out of date, because nothing references it:

```console runnable
$ echo 'import { idOf } from "../../core/dist/index.js"' > packages/app/src/index.ts

$ echo 'console.log(idOf("u_2"))' >> packages/app/src/index.ts

$ tsc -b --verbose
```
```text
10:12:10 AM - Projects in this build:
    * packages/shared/tsconfig.json
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

10:12:10 AM - Project 'packages/shared/tsconfig.json' is up to date because newest input 'packages/shared/src/index.ts' is older than output 'packages/shared/tsconfig.tsbuildinfo'

10:12:10 AM - Project 'packages/core/tsconfig.json' is up to date because newest input 'packages/core/src/index.ts' is older than output 'packages/core/tsconfig.tsbuildinfo'

10:12:10 AM - Project 'packages/app/tsconfig.json' is out of date because output 'packages/app/tsconfig.tsbuildinfo' is older than input 'packages/app/src/index.ts'

10:12:10 AM - Building project 'packages/app/tsconfig.json'...
```

`shared` and `core` are skipped — "up to date" — and only `app` rebuilds. A change at the top costs one project. Edit the **bottom** layer, `shared`, and the cost is the whole chain above it:

```console runnable
$ echo 'export type ID = string & { readonly brand: unique symbol }' > packages/shared/src/index.ts

$ echo 'export type Email = string & { readonly brandE: unique symbol }' >> packages/shared/src/index.ts

$ tsc -b --verbose
```
```text
10:12:18 AM - Projects in this build:
    * packages/shared/tsconfig.json
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

10:12:18 AM - Project 'packages/shared/tsconfig.json' is out of date because output 'packages/shared/tsconfig.tsbuildinfo' is older than input 'packages/shared/src/index.ts'

10:12:18 AM - Building project 'packages/shared/tsconfig.json'...

10:12:18 AM - Project 'packages/core/tsconfig.json' is out of date because output 'packages/core/tsconfig.tsbuildinfo' is older than input 'packages/shared/dist/index.d.ts'

10:12:18 AM - Building project 'packages/core/tsconfig.json'...

10:12:18 AM - Project 'packages/app/tsconfig.json' is out of date because output 'packages/app/tsconfig.tsbuildinfo' is older than input 'packages/shared/dist/index.d.ts'

10:12:18 AM - Building project 'packages/app/tsconfig.json'...
```

Editing `shared` rebuilt all three, and the reasons name the chain: `core` and `app` are out of date because `shared`'s rebuilt declaration is newer than their last build. This is the cost model in one screen. Code at the bottom is expensive to change and cheap to depend on; code at the top is cheap to change and depended on by nothing. You put things where their change-cost matches how often they change.

```quiz
id: lr-blast-radius
question: "In an `app` → `core` → `shared` graph, you edit only `core`. Which projects does `tsc -b` rebuild?"
options:
  - text: "`core` and `app` — the edited project and everything that references it, directly or through the chain"
    correct: true
  - "Only `core` — a project rebuild never affects others"
  - "All three — any edit rebuilds the whole graph"
  - "`core` and `shared` — a project rebuilds its dependencies"
explain: "A change rebuilds the edited project and every project above it that references it. `app` references `core`, so both rebuild; `shared` is below `core` and is unaffected. Dependencies are not rebuilt by their dependents — they were already current."
```

## Designing the layers

The three-layer example scales to the rules you actually use:

- **Put widely-used code in small leaf projects.** A `shared` or `types` project that many others reference should be small and stable. It is at the bottom, so every edit to it is expensive — keep those edits rare by keeping the project focused.
- **Let dependencies flow one way.** `app` depends on `core` depends on `shared`, never the reverse. One-way flow is what makes the graph a layering at all; a back-edge is a cycle, which the next lesson shows the compiler rejects outright.
- **Split along seams that change independently.** The point of a boundary is that one side can change without re-checking the other. If two "projects" always change together, the boundary buys nothing but overhead — merge them. If one folder is edited constantly and another never, that seam is worth a boundary.
- **Keep the frequently-edited code near the top.** A UI or a CLI that you touch all day should sit high in the graph, where its rebuilds cost only itself. Pushing volatile code down into a leaf makes every small change re-check everything above it.

A good layering is one where the edit you make most often rebuilds the least. That is the whole game: the graph's shape is a bet about which parts of the codebase change together, and a bet that pays off keeps the inner loop fast.

```mistakes
- **Putting volatile code in a leaf project.** Code at the bottom of the graph is re-checked by everything above it on every change. Frequently-edited code belongs near the top, not in a shared leaf.
- **Letting dependencies point both ways.** `app` → `core` → `shared` is a layering; a `shared` that reaches back into `core` is a cycle the compiler rejects. Keep the arrows flowing one direction.
- **Splitting two things that always change together.** A boundary only pays off when the two sides can change independently. A project that is always edited alongside its neighbor is overhead — the win is in seams that move on their own.
- **Making one giant project to avoid the overhead.** The opposite mistake: one project means every edit re-checks everything. The boundaries are what keep rebuilds small; the skill is drawing them where changes actually divide.
```

## Practice

```task
id: lr-three-layers
title: Build a three-layer graph in order
goal: |
  Work in `~/lab/project-references-and-monorepos/layers-task`. Build three composite projects in a one-way chain. `packages/base` exports `const PREFIX = "id_"`. `packages/mid` references `base`, imports `PREFIX` from `../../base/dist/index.js`, and exports `make(n: number): string` returning `PREFIX + n`. `packages/top` references `mid`, imports `make`, and prints `make(7)`. Add a root solution `tsconfig.json` referencing all three.

  Build the whole graph with `tsc --build` at the root, then run `node packages/top/dist/index.js`. It must print:

  ```
  id_7
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/layers-task/packages/base/src /home/learner/lab/project-references-and-monorepos/layers-task/packages/mid/src /home/learner/lab/project-references-and-monorepos/layers-task/packages/top/src
hints:
  - "Each of `base`, `mid`, `top` sets `\"composite\": true`. `mid` references `../base`; `top` references `../mid`."
  - "Dependencies flow one way: `top` → `mid` → `base`. Import each dependency from its `dist` output path."
  - "The root `tsconfig.json` has `\"files\": []` and references all three packages."
checks:
  - name: The dependencies flow one way through the chain
    run: cd /home/learner/lab/project-references-and-monorepos/layers-task && node -e "const m=require('./packages/mid/tsconfig.json').references.map(r=>r.path); const t=require('./packages/top/tsconfig.json').references.map(r=>r.path); console.log(m.join()==='../base'&&t.join()==='../mid')"
    expect: 'true'
  - name: One root build produces all three outputs
    run: cd /home/learner/lab/project-references-and-monorepos/layers-task && tsc --build && test -f packages/base/dist/index.js && test -f packages/mid/dist/index.js && test -f packages/top/dist/index.js && echo ok
    expect: ok
  - name: The top layer runs through the chain
    run: cd /home/learner/lab/project-references-and-monorepos/layers-task && node packages/top/dist/index.js
    expect: id_7
solution: |
  cd ~/lab/project-references-and-monorepos/layers-task
  cat > packages/base/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "include": ["src"]
  }
  EOF
  echo 'export const PREFIX = "id_"' > packages/base/src/index.ts
  cat > packages/mid/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "references": [{ "path": "../base" }],
    "include": ["src"]
  }
  EOF
  cat > packages/mid/src/index.ts <<'EOF'
  import { PREFIX } from "../../base/dist/index.js"

  export function make(n: number): string {
    return PREFIX + n
  }
  EOF
  cat > packages/top/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "references": [{ "path": "../mid" }],
    "include": ["src"]
  }
  EOF
  cat > packages/top/src/index.ts <<'EOF'
  import { make } from "../../mid/dist/index.js"

  console.log(make(7))
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "files": [],
    "references": [
      { "path": "./packages/base" },
      { "path": "./packages/mid" },
      { "path": "./packages/top" }
    ]
  }
  EOF
  tsc --build
  node packages/top/dist/index.js
```
