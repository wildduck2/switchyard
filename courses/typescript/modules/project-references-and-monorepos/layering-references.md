---
id: layering-references
title: "Layering references"
summary: "The shape of a project graph decides how much rebuilds and how much stays cached, so where you draw the boundaries is a decision about performance as much as about organization. This lesson builds a graph of three layers, a leaf `shared` project, a `core` that depends on it and an `app` on top. It watches `tsc --build` build them in dependency order, edits one layer at a time to see which projects rebuild, and draws out the design rules. Keep shared code in small leaf projects, let dependencies flow one way and split along the lines that change independently."
minutes: 24
objectives:
  - "Build a project graph of three layers and read its build order"
  - "Predict which projects rebuild when one layer changes"
  - "Explain why small leaf projects keep rebuilds cheap"
  - "Keep dependencies flowing one way, from leaves up to the app"
  - "Choose project boundaries along the seams that change independently"
sources:
  - title: "TypeScript Handbook: Project References Guidance"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html#guidance
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
resources:
  - title: "TSConfig Reference: composite"
    url: https://www.typescriptlang.org/tsconfig/#composite
    kind: reference
    note: "Every project in a layered graph except the top one is composite, because the layer above it references it. It is the reference for the setting that makes a project a unit that build mode can build and cache."
  - title: "TSConfig Reference: references"
    url: https://www.typescriptlang.org/tsconfig/#references
    kind: reference
    note: "The array that each project uses to name the projects that it depends on. In a layered graph, these references are the edges, the links that go one way, from each layer down to the one below it."
---

## Boundaries are a build decision

Once a codebase is a graph of projects, the shape of that graph is more than tidiness, because it decides what the compiler has to do again after an edit. Build mode checks and emits a project again when one of its inputs changes. When the edit changes the declarations of that project, build mode also checks again every project that reads them, directly or through the chain. So a change low in the graph can ripple up to everything above it, and a change at the top ripples nowhere.

That gives a concrete rule for where to put code. Code that changes often and has one user belongs near the top, where a change rebuilds only itself. Code that many projects depend on belongs in a small leaf project that changes rarely, so that the frequent edits elsewhere never touch it. The layers are not about neatness. They keep the reach of a typical edit small.

## A graph of three layers

The smallest graph that shows real layers has three projects. A `shared` leaf holds a branded ID type, the kind of thing that every layer needs, a `core` builds on it and an `app` sits on top. Dependencies point one way, `app` to `core` and `core` to `shared`, and each lower layer is composite, because something references it.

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

These commands print nothing. Build it with `--verbose`, and the order follows the graph, bottom first.

```console runnable
$ tsc -b --verbose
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

`shared` builds first, then `core`, which needs the declarations of `shared`, and then `app`. Each one is out of date for the same reason, because no `.tsbuildinfo` exists yet. The app runs.

```console runnable
$ node packages/app/dist/index.js
u_1
```

`idOf` casts the string to `ID`, and a brand exists only in the types, so the program prints the plain string `u_1`.

## Where a change lands

Now see what the layers do. Edit the top layer, `app`, and rebuild. Only `app` is out of date, because nothing references it.

```console runnable
$ echo 'import { idOf } from "../../core/dist/index.js"' > packages/app/src/index.ts

$ echo 'console.log(idOf("u_2"))' >> packages/app/src/index.ts

$ tsc -b --verbose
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

The two `echo` commands write a new `src/index.ts` for `app` and print nothing. `shared` and `core` are up to date and skipped, and only `app` rebuilds, because its source is newer than its `.tsbuildinfo`. A change at the top costs one project. Edit the bottom layer, `shared`, and the cost is the whole chain above it.

```console runnable
$ echo 'export type ID = string & { readonly brand: unique symbol }' > packages/shared/src/index.ts

$ echo 'export type Email = string & { readonly brandE: unique symbol }' >> packages/shared/src/index.ts

$ tsc -b --verbose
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

Editing `shared` rebuilt all three, and the reasons name the chain. `core` and `app` are out of date `because output ... is older than input 'packages/shared/dist/index.d.ts'`. The new `Email` type changed the declaration of `shared`, and both projects read it, `core` directly and `app` through the declaration of `core`, which imports `ID` from `shared`.

The ripple follows the declarations, not the source. Change only the body of `idOf` in `core`, and build again.

```console runnable
$ cat > packages/core/src/index.ts <<'EOF'
import type { ID } from "../../shared/dist/index.js"

export function idOf(s: string): ID {
  return s.trim() as ID
}
EOF

$ tsc -b --verbose
10:12:26 AM - Projects in this build:
    * packages/shared/tsconfig.json
    * packages/core/tsconfig.json
    * packages/app/tsconfig.json
    * tsconfig.json

10:12:26 AM - Project 'packages/shared/tsconfig.json' is up to date because newest input 'packages/shared/src/index.ts' is older than output 'packages/shared/tsconfig.tsbuildinfo'

10:12:26 AM - Project 'packages/core/tsconfig.json' is out of date because output 'packages/core/tsconfig.tsbuildinfo' is older than input 'packages/core/src/index.ts'

10:12:26 AM - Building project 'packages/core/tsconfig.json'...

10:12:26 AM - Project 'packages/app/tsconfig.json' is up to date with .d.ts files from its dependencies

10:12:26 AM - Updating output timestamps of project 'packages/app/tsconfig.json'...
```

`core` rebuilt, but its declaration came out the same, because the edit changed only the body of `idOf`. So `app` is `up to date with .d.ts files from its dependencies`, and build mode only updates its timestamps instead of checking it again. This is the cost model in one screen. Code at the bottom is expensive to change and cheap to depend on, and code at the top is cheap to change, with nothing that depends on it. You put each part where the cost of changing it matches how often it changes.

```quiz
id: lr-blast-radius
question: "In a graph where `app` references `core` and `core` references `shared`, you add a new export to `core`. Which projects does `tsc -b` rebuild?"
options:
  - text: "`core` and `app`, because the new export changes the declarations of `core`, and `app` reads them"
    correct: true
  - "Only `core`, because a rebuild never affects other projects"
  - "All three, because any edit rebuilds the whole graph"
  - "`core` and `shared`, because a project rebuilds its dependencies"
explain: "An edit that changes the declarations of a project rebuilds that project and every project above it that reads those declarations. `app` references `core`, so both rebuild. `shared` is below `core` and is unaffected, because it was already current. An edit that left the declarations of `core` the same would rebuild only `core`."
```

## Designing the layers

The example with three layers scales to the rules that you use in practice.

- Put widely used code in small leaf projects. A `shared` or `types` project that many others reference should be small and stable. It sits at the bottom, so an edit to its declarations is expensive, and a focused project keeps those edits rare.
- Let dependencies flow one way. `app` depends on `core`, and `core` depends on `shared`, never the reverse. Flow in one direction is what makes the graph a set of layers at all. An edge back down the other way is a cycle, and the last lesson of this module shows that the compiler rejects it.
- Split along seams that change independently. The point of a boundary is that one side can change without checking the other again. If two projects always change together, the boundary buys nothing but overhead, so merge them. If one folder is edited all the time and another never, that seam is worth a boundary.
- Keep the code that you edit most near the top. A UI or a CLI that you touch all day should sit high in the graph, where its rebuilds cost only itself. Pushing code that changes often down into a leaf makes every small change check everything above it again.

A good set of layers is one where the edit that you make most often rebuilds the least. The shape of the graph is a bet about which parts of the codebase change together, and a bet that pays off keeps the loop of editing and building fast.

```mistakes
- **Putting code that changes often in a leaf project.** Code at the bottom of the graph is checked again by everything above it whenever its declarations change. Code that you edit often belongs near the top, not in a shared leaf.
- **Letting dependencies point both ways.** A chain from `app` to `core` to `shared` is a set of layers. A `shared` that reaches back into `core` is a cycle, which the compiler rejects. Keep every reference pointing down.
- **Splitting two things that always change together.** A boundary pays off only when the two sides can change independently. A project that you always edit along with its neighbor is overhead. The win is in seams that move on their own.
- **Making one large project to avoid the overhead.** This is the opposite mistake. One project means that every edit checks everything again. The boundaries keep rebuilds small, and the skill is drawing them where changes divide.
```

## Practice

```task
id: lr-three-layers
title: Build a graph of three layers in order
goal: |
  Work in `~/lab/project-references-and-monorepos/layers-task`. Build three composite projects in a chain that points one way. `packages/base` exports `const PREFIX = "id_"`. `packages/mid` references `base`, imports `PREFIX` from `../../base/dist/index.js` and exports `make(n: number): string`, which returns `PREFIX + n`. `packages/top` references `mid`, imports `make` and prints `make(7)`. Add a root solution `tsconfig.json` that references all three, and build the whole graph with `tsc --build` at the root.

  One check reads the configs of `mid` and `top`, tests that `mid` references only `../base` and `top` references only `../mid`, and prints `true`. Another builds, tests that all three `dist/index.js` files exist and prints `ok`. The last runs `node packages/top/dist/index.js`, which must print exactly:

  ```
  id_7
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/layers-task/packages/base/src /home/learner/lab/project-references-and-monorepos/layers-task/packages/mid/src /home/learner/lab/project-references-and-monorepos/layers-task/packages/top/src
hints:
  - "Each of `base`, `mid` and `top` sets `\"composite\": true`. `mid` references `../base`, and `top` references `../mid`."
  - "Dependencies flow one way, from `top` to `mid` to `base`. Import each dependency from its `dist` output path."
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
