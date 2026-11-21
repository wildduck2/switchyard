---
id: workspaces-and-package-managers
title: "Workspaces and package managers"
summary: "A monorepo has two separate jobs, and they belong to two different tools. The package manager resolves `@scope/pkg` imports to the sibling on disk and installs shared dependencies once. Project references give the compiler the build order and the type checking across projects. This lesson wires the two together, an npm workspace whose packages import each other by name and `references` that make `tsc --build` build a dependency before the package that uses it. It runs the result, and explains how the same split works with pnpm and bun, even though they link packages differently."
minutes: 25
objectives:
  - "Separate the job of the package manager, resolving names and installing, from the job of references, ordering the build and checking"
  - "Import a sibling package by name and reference it for the build in the same repo"
  - "Build a workspace with `tsc --build` and run it with `node`"
  - "Explain that references belong to TypeScript and do not depend on npm, pnpm or bun"
  - "Describe how pnpm and bun workspaces change the linking but not the references"
sources:
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
  - title: "npm Docs: workspaces"
    url: https://docs.npmjs.com/cli/v10/using-npm/workspaces
resources:
  - title: "pnpm: Workspaces"
    url: https://pnpm.io/workspaces
    kind: reference
    note: "How pnpm runs a monorepo. A `pnpm-workspace.yaml` lists the packages, and a content addressed store with a strict symlink layout links them. The references in each tsconfig stay the same, and only the linking differs."
  - title: "Bun: Workspaces"
    url: https://bun.sh/docs/install/workspaces
    kind: reference
    note: "Workspaces in Bun, declared in the root `package.json` as in npm. Local packages resolve by name in the same way, and the installer of Bun does the linking. TypeScript references sit on top in the same way."
---

## Two jobs, two tools

A monorepo asks for two things that sound alike but are not. When `@acme/app` writes `import { greet } from "@acme/core"`, two different questions need an answer.

1. Where on disk is `@acme/core`? This question comes up at resolution time, and the package manager answers it. A workspace install symlinks the sibling into `node_modules/@acme/core`, so the name resolves to the local folder. [[the-project-layout]] built this setup, a root `package.json` with a `workspaces` field, one `npm install` and siblings that import each other by name.
2. In what order do the projects compile, and does `app` type-check against the real surface of `core`? This question comes up at build time, TypeScript answers it, and the answer is project references. A reference makes `tsc --build` build `core` first and check `app` against the emitted declarations of `core`.

Neither tool does the job of the other. Workspaces know nothing about build order or type checking, and references know nothing about installing packages or resolving a bare name at runtime. A real monorepo uses both at once, the workspace so that the name resolves and `node` can run the output, and the references so that the compiler builds and checks in the right order.

## Both at once

The smallest repo that uses both has three parts. The root declares a workspace. `@acme/core` is a composite project that ships its types through an `exports` map. `@acme/app` depends on `@acme/core` in its manifest, references it in its tsconfig and imports it by name.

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

These commands print nothing. Now `@acme/app`. Its manifest lists `@acme/core` as a dependency, so that the workspace links it, and its tsconfig references `../core`, so that the build orders them. The import is `@acme/core`, the package name, not a relative path into the folder of `core`.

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

First the package manager does its job. One `npm install` at the root links the siblings.

```console runnable
$ npm install

added 2 packages, and audited 5 packages in 1s

found 0 vulnerabilities
```

`added 2 packages` counts the two workspace packages that npm linked into `node_modules`. `audited 5 packages` is the number of entries that npm checked for known security advisories, and `found 0 vulnerabilities` is the result. The time at the end of the line varies from run to run. The link is what makes the name `@acme/core` resolve to `packages/core`. `readlink` prints where a symlink points.

```console runnable
$ readlink node_modules/@acme/core
../../packages/core
```

The path is relative to the folder of the link, `node_modules/@acme`, so it climbs two folders up to the root and goes into `packages/core`. `node_modules/@acme/app` points at `../../packages/app` in the same way. Then TypeScript does its job. `tsc -b packages/app` builds `core` first, because of the reference, and emits its `dist` with the declarations. Then it builds `app`, which resolves `@acme/core` through the symlink to the `exports` map of `core`, and checks against the `types` file that it points at.

```console runnable
$ tsc -b packages/app
```

The build prints nothing, so it succeeded. Because the symlink and the output both exist, `node` runs `app` and resolves `@acme/core` the same way that the compiler did, through the workspace link to the `dist` folder of `core`.

```console runnable
$ node packages/app/dist/index.js
hello, workspace
```

The two mechanisms met in the middle. The reference built `dist/index.d.ts` and `dist/index.js` in `core`, and the workspace symlink pointed the name `@acme/core` at the package whose `exports` serve those files. Resolution found the files, and references built them in order.

```quiz
id: wpm-two-jobs
question: "In a monorepo, what does a project reference do that a workspace does not?"
options:
  - text: "It gives the compiler the build order and the declarations to check against, because the workspace only resolves the name to a folder and installs"
    correct: true
  - "It installs the dependency from the registry, because references download packages"
  - "It symlinks the sibling package into `node_modules`, because references create links"
  - "It replaces the `dependencies` entry in `package.json`, because the reference names the package"
explain: "The workspace resolves `@acme/core` to the sibling folder and links it, which is name resolution and install. The reference belongs to TypeScript. It orders the build so that the dependency is compiled first, and checks the package that depends on it against the emitted `.d.ts`. You need both, one for resolution and running, and one for build order and checking."
```

## The package manager can change

A reference belongs to TypeScript, so it does not care which tool manages the packages. Swap npm for pnpm or bun, and the `references` in every tsconfig stay the same. Only the way that the sibling gets linked changes.

- npm hoists shared dependencies to the root `node_modules` and symlinks each workspace package in by name. The `workspaces` field in the root `package.json` lists the packages.
- pnpm keeps a single content addressed store and builds a strict symlink layout, so that a package can import only what it declares. A separate `pnpm-workspace.yaml` lists the packages. The stricter layout catches missing `dependencies` entries that the hoisting of npm would let pass.
- bun reads the same `workspaces` field from the root `package.json` that npm uses, and links the siblings with its own fast installer.

With all three, the sibling ends up resolvable by name, which is all that the compiler and `node` need. `tsc --build` reads the `references`, not the lockfile, so the same reference graph builds the same way under any of them. This sandbox has npm, so the examples use it. With pnpm or bun, only the install command and the place of the workspace list change.

Hold on to the division of labor. Use the workspace feature of the package manager to make names resolve and to install once, and use TypeScript references to order the build and check across the seams. [[module-resolution]] covers how a bare name like `@acme/core` turns into a file in the first place, which is the resolution half that the workspace symlink plugs into.

```mistakes
- **Depending on a sibling but forgetting to reference it.** The `dependencies` entry makes the name resolve at runtime, but it does not order the build. Add the `references` entry too, or `tsc --build` may compile the package that depends on the sibling before the sibling is built.
- **Referencing a sibling but forgetting to depend on it.** The reference orders the build, but without the `dependencies` entry and the install that links it, the name `@acme/core` does not resolve, and the import fails. You need both halves.
- **Importing a workspace sibling by relative path.** Write `import "@acme/core"`, not `../core/dist/index.js`. The name resolves through the workspace link and keeps working when the package moves, and a relative path into the folder of another package does not.
- **Assuming that references change with the package manager.** `references` belong to TypeScript and stay the same under npm, pnpm or bun. Only the install command and the place of the workspace list differ.
```

## Practice

```task
id: wpm-workspace-references
title: Wire a workspace with references
goal: |
  Work in `~/lab/project-references-and-monorepos/ws-task`. Build an npm workspace of two packages that is also wired with references. The root `package.json` is private and declares `workspaces: ["packages/*"]`. `@acme/money` is a composite project that exports `format(n: number): string`, which returns `"$" + n`, with an `exports` map that points at its `dist`. `@acme/shop` depends on `@acme/money`, references it, imports `format` by name and prints `format(5)`. Run `npm install` at the root, and build with `tsc --build packages/shop`.

  One check runs `npm install`, tests that `node_modules/@acme/money` is a symlink and prints `linked`. Another reads the manifest and the tsconfig of `shop`, tests that it depends on and references `money`, and prints `true`. The last builds and runs `node packages/shop/dist/index.js`, which must print exactly:

  ```
  $5
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/ws-task/packages/money/src /home/learner/lab/project-references-and-monorepos/ws-task/packages/shop/src
hints:
  - "`@acme/money` sets `\"composite\": true` and an `exports` map with `types` and `default` pointing into `dist`. `@acme/shop` lists `@acme/money` in `dependencies` and `{ \"path\": \"../money\" }` in `references`."
  - "`@acme/shop` imports by the name `@acme/money`, not by a relative path."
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
