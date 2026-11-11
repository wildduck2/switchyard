---
id: workspaces-and-package-managers
title: "Workspaces and package managers"
summary: "A monorepo has two separate jobs to do, and they belong to two different tools: the package manager resolves `@scope/pkg` imports to the sibling on disk and installs shared dependencies once, while TypeScript's project references give the compiler the build order and the cross-project type-checking. This lesson wires the two together — an npm workspace whose packages import each other by name, plus `references` so `tsc --build` builds a dependency before the package that uses it — runs the result, and explains how the same split works with pnpm and bun even though their linking differs."
minutes: 25
objectives:
  - "Separate the package manager's job (name resolution, install) from references' job (build order, checking)"
  - "Import a sibling package by name and reference it for the build in the same repo"
  - "Build a workspace with `tsc --build` and run it with `node`"
  - "Explain that references are a TypeScript concept, independent of npm, pnpm, or bun"
  - "Describe how pnpm and bun workspaces change the linking but not the references"
sources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
  - title: "npm docs: workspaces"
    url: https://docs.npmjs.com/cli/v10/using-npm/workspaces
resources:
  - title: "pnpm: Workspaces"
    url: https://pnpm.io/workspaces
    kind: reference
    note: "pnpm's take on a monorepo: a `pnpm-workspace.yaml` lists the packages, and a content-addressed store with a strict symlink layout links them. The references in each tsconfig are unchanged; only the linking differs."
  - title: "Bun: Workspaces"
    url: https://bun.sh/docs/install/workspaces
    kind: reference
    note: "Bun's workspaces, declared in the root `package.json` like npm's. Same idea — local packages resolve by name — with Bun's installer doing the linking. TypeScript references sit on top the same way."
---

## Two jobs, two tools

A monorepo asks for two things that sound alike but are not. When `@acme/app` writes `import { greet } from "@acme/core"`, two different questions have to be answered:

1. **At resolution time** — where on disk is `@acme/core`? That is the **package manager's** job. A workspace install symlinks the sibling into `node_modules/@acme/core`, so the name resolves to the local folder. The module [[the-project-layout]] built exactly this: a root `package.json` with a `workspaces` field, one `npm install`, and siblings importable by name.
2. **At build time** — in what order do the projects compile, and does `app` type-check against `core`'s real surface? That is **TypeScript's** job, and the answer is project **references**. A reference makes `tsc --build` build `core` first and check `app` against `core`'s emitted declarations.

Neither tool does the other's job. Workspaces know nothing about build order or type-checking; references know nothing about installing packages or resolving a bare name at runtime. A real monorepo uses both at once: the workspace so the name resolves and `node` can run the output, the references so the compiler builds and checks in the right order.

## Both at once

Here is the smallest repo that uses both. The root declares a workspace; `@acme/core` is a composite project that ships its types through an `exports` map; `@acme/app` depends on `@acme/core` in its manifest *and* references it in its tsconfig, and imports it **by name**:

```console runnable
$ mkdir -p ~/lab/project-references-and-monorepos/ws/packages/core/src ~/lab/project-references-and-monorepos/ws/packages/app/src

$ cd ~/lab/project-references-and-monorepos/ws

$ cat > package.json <<'EOF'
{ "name": "acme", "private": true, "workspaces": ["packages/*"] }
EOF

$ cat > packages/core/package.json <<'EOF'
{
  "name": "@acme/core",
  "version": "1.0.0",
  "type": "module",
  "main": "dist/index.js",
  "types": "dist/index.d.ts",
  "exports": { ".": { "types": "./dist/index.d.ts", "default": "./dist/index.js" } }
}
EOF

$ cat > packages/core/tsconfig.json <<'EOF'
{
  "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "include": ["src"]
}
EOF

$ cat > packages/core/src/index.ts <<'EOF'
export function greet(name: string): string {
  return `hello, ${name}`
}
EOF
```

Now `@acme/app`. Its manifest lists `@acme/core` as a dependency (so the workspace links it), and its tsconfig references `../core` (so the build orders them). The import is `@acme/core`, the package name — not a relative path into `core`'s folder:

```console runnable
$ cat > packages/app/package.json <<'EOF'
{
  "name": "@acme/app",
  "version": "1.0.0",
  "type": "module",
  "dependencies": { "@acme/core": "1.0.0" }
}
EOF

$ cat > packages/app/tsconfig.json <<'EOF'
{
  "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "nodenext" },
  "references": [{ "path": "../core" }],
  "include": ["src"]
}
EOF

$ cat > packages/app/src/index.ts <<'EOF'
import { greet } from "@acme/core"

console.log(greet("workspace"))
EOF
```

First the package manager does its job — one root `npm install` links the sibling:

```console runnable
$ npm install

added 2 packages, and audited 5 packages in 1s

found 0 vulnerabilities
```

The link is what makes the name `@acme/core` resolve to `packages/core`:

```console runnable
$ ls -l node_modules/@acme
```
```text
app -> ../../packages/app
core -> ../../packages/core
```

Then TypeScript does its job. `tsc -b packages/app` builds `core` first (the reference), emitting its `dist` and declarations, then builds `app`, which resolves `@acme/core` through the symlink to `core`'s `exports` and checks against the `types` it points at:

```console runnable
$ tsc -b packages/app
```

A silent, clean build. And because the symlink and the output both exist, `node` runs `app` and resolves `@acme/core` the same way the compiler did — through the workspace link to `core`'s `dist`:

```console runnable
$ node packages/app/dist/index.js
hello, workspace
```

The two mechanisms met in the middle. The reference built `core`'s `dist/index.d.ts` and `dist/index.js`; the workspace symlink pointed the name `@acme/core` at the package whose `exports` serve those files. Resolution found the files, references built them in order.

```quiz
id: wpm-two-jobs
question: "In a monorepo, what does a project reference do that a workspace does not?"
options:
  - text: "It gives the compiler the build order and makes `tsc --build` check a package against its dependency's declarations; the workspace only resolves the name to a folder and installs"
    correct: true
  - "It installs the dependency from the registry"
  - "It symlinks the sibling package into `node_modules`"
  - "It replaces the need for a `dependencies` entry in `package.json`"
explain: "The workspace resolves `@acme/core` to the sibling folder and links it; that is name resolution and install. The reference is TypeScript's: it orders the build so the dependency is compiled first and checks the dependent against the dependency's emitted `.d.ts`. You need both — one for resolution and running, one for build order and checking."
```

## The package manager is swappable

Because a reference is a TypeScript concept, it does not care which tool manages the packages. Swap npm for **pnpm** or **bun** and the `references` in every tsconfig are untouched — what changes is only how the sibling gets linked:

- **npm** hoists shared dependencies to the root `node_modules` and symlinks each workspace package in by name. The `workspaces` field in the root `package.json` lists the packages.
- **pnpm** keeps a single content-addressed store and builds a strict symlink layout, so a package can import only what it actually declares. Workspaces are listed in a separate `pnpm-workspace.yaml`. The stricter layout catches missing `dependencies` entries that npm's hoisting would let slide.
- **bun** reads the same `workspaces` field npm uses from the root `package.json` and links the siblings with its own fast installer.

In all three, the sibling ends up resolvable by name, which is all the compiler and `node` need. `tsc --build` reads the `references`, not the lockfile, so the exact same reference graph builds identically under any of them. (This sandbox has npm, so the runnable examples use it; the pnpm and bun equivalents differ only in the install command and where the workspace list lives.)

The division of labor is the thing to hold onto. Reach for the package manager's workspace feature to make names resolve and to install once; reach for TypeScript's references to order the build and check across the seams. The module [[module-resolution]] covers how a bare name like `@acme/core` turns into a file in the first place — the resolution half that the workspace symlink plugs into.

```mistakes
- **Depending on a sibling but forgetting to reference it.** The `dependencies` entry makes the name resolve at runtime; it does not order the build. Add the `references` entry too, or `tsc --build` may compile the dependent before its dependency exists.
- **Referencing a sibling but forgetting to depend on it.** The reference orders the build, but without the `dependencies` entry (and the install that links it) the name `@acme/core` does not resolve and the import fails. Both halves are needed.
- **Importing a workspace sibling by relative path.** Write `import "@acme/core"`, not `../core/dist/index.js`. The name resolves through the workspace link and survives the package moving; a relative path into another package's folder does not.
- **Assuming references change with the package manager.** `references` are TypeScript's and identical under npm, pnpm, or bun. Only the install command and the workspace-list location differ.
```

## Practice

```task
id: wpm-workspace-references
title: Wire a workspace with references
goal: |
  Work in `~/lab/project-references-and-monorepos/ws-task`. Build an npm workspace of two packages that is also wired with references. The root `package.json` is private and declares `workspaces: ["packages/*"]`. `@acme/money` is a composite project that exports `format(n: number): string` returning `"$" + n`, with an `exports` map pointing at its `dist`. `@acme/shop` depends on `@acme/money`, references it, imports `format` by name, and prints `format(5)`.

  Run `npm install` at the root, build with `tsc --build packages/shop`, then run `node packages/shop/dist/index.js`. It must print:

  ```
  $5
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/ws-task/packages/money/src /home/learner/lab/project-references-and-monorepos/ws-task/packages/shop/src
hints:
  - "`@acme/money` sets `\"composite\": true` and an `exports` map with `types` and `default` pointing into `dist`. `@acme/shop` lists `@acme/money` in `dependencies` and `{ \"path\": \"../money\" }` in `references`."
  - "`@acme/shop` imports by the name `@acme/money`, not a relative path."
  - "Run `npm install` once at the root, then `tsc --build packages/shop`."
checks:
  - name: The install linked the sibling by name
    run: cd /home/learner/lab/project-references-and-monorepos/ws-task && npm install >/dev/null 2>&1 && test -L node_modules/@acme/money && echo linked
    expect: linked
  - name: shop references and depends on money
    run: cd /home/learner/lab/project-references-and-monorepos/ws-task && node -e "const p=require('./packages/shop/package.json'); const t=require('./packages/shop/tsconfig.json'); console.log(!!p.dependencies['@acme/money'] && t.references.some(r=>r.path==='../money'))"
    expect: 'true'
  - name: The build orders money before shop and shop runs by name
    run: cd /home/learner/lab/project-references-and-monorepos/ws-task && tsc --build packages/shop && node packages/shop/dist/index.js
    expect: $5
solution: |
  cd ~/lab/project-references-and-monorepos/ws-task
  cat > package.json <<'EOF'
  { "name": "acme-shop", "private": true, "workspaces": ["packages/*"] }
  EOF
  cat > packages/money/package.json <<'EOF'
  {
    "name": "@acme/money",
    "version": "1.0.0",
    "type": "module",
    "main": "dist/index.js",
    "types": "dist/index.d.ts",
    "exports": { ".": { "types": "./dist/index.d.ts", "default": "./dist/index.js" } }
  }
  EOF
  cat > packages/money/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "composite": true, "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "include": ["src"]
  }
  EOF
  cat > packages/money/src/index.ts <<'EOF'
  export function format(n: number): string {
    return "$" + n
  }
  EOF
  cat > packages/shop/package.json <<'EOF'
  {
    "name": "@acme/shop",
    "version": "1.0.0",
    "type": "module",
    "dependencies": { "@acme/money": "1.0.0" }
  }
  EOF
  cat > packages/shop/tsconfig.json <<'EOF'
  {
    "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "nodenext" },
    "references": [{ "path": "../money" }],
    "include": ["src"]
  }
  EOF
  cat > packages/shop/src/index.ts <<'EOF'
  import { format } from "@acme/money"

  console.log(format(5))
  EOF
  npm install
  tsc --build packages/shop
  node packages/shop/dist/index.js
```
