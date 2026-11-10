---
id: workspaces-intro
title: "Workspaces, a first look"
summary: "A workspace is several packages kept in one repository and installed together — a root `package.json` with a `workspaces` field lists the package folders, and one `npm install` at the root links them so a package can import its sibling by name. The sibling is not downloaded from the registry; npm symlinks it into `node_modules`, so an edit in one package is seen by the other with no republish. This lesson builds a two-package workspace, runs the install, reads the symlinks it creates, and runs code in one package that imports the other."
minutes: 24
objectives:
  - "Define a workspace with a root `package.json` and the `workspaces` field"
  - "Install every package together with one root `npm install`"
  - "Explain how npm symlinks a workspace package into `node_modules`"
  - "Import one workspace package from another by its name"
  - "Recognize when a monorepo earns its keep"
sources:
  - title: "npm docs: workspaces"
    url: https://docs.npmjs.com/cli/v10/using-npm/workspaces
  - title: "npm docs: package.json workspaces"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#workspaces
  - title: "Node.js: Packages — local paths and symlinks"
    url: https://nodejs.org/api/packages.html#package-entry-points
resources:
  - title: "npm docs: npm-install (workspaces)"
    url: https://docs.npmjs.com/cli/v10/commands/npm-install#workspaces
    kind: docs
    note: "How a single root install resolves every workspace package at once, hoists shared dependencies, and symlinks each local package into the root `node_modules` so siblings resolve by name."
  - title: "TypeScript Handbook: project references"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
    kind: reference
    note: "The TypeScript side of a monorepo — how `references` in tsconfig lets the compiler build packages in dependency order, which this course picks up in its project-references module."
---

## Many packages, one repository

So far a package has been one folder with one `package.json`. A **workspace** (or monorepo) is several packages living in one repository, installed and managed together. Instead of publishing each one and installing it into the others, you keep them side by side — a `ui` package, a `core` package, a `cli` that uses both — and npm wires them together locally, so a change in `core` is instantly visible to `cli` with no publish step in between.

The setup is a root `package.json` with a `workspaces` field: an array of the folders (or globs) that hold the packages. The root itself is usually `"private": true`, because it is a container, not something you publish.

```console
{
  "name": "acme",
  "private": true,
  "workspaces": ["packages/*"]
}
```

`"packages/*"` means every immediate subfolder of `packages` that has its own `package.json` is a workspace package. The root has no `version` and ships nowhere; it exists to tie the packages together.

## Build the workspace

Here is a two-package workspace: a `@acme/util` package that exports a function, and a `@acme/app` package that depends on it and calls it. Build the root and both packages:

```console runnable
$ mkdir -p ~/lab/the-project-layout/ws/packages/util ~/lab/the-project-layout/ws/packages/app

$ cd ~/lab/the-project-layout/ws

$ cat > package.json <<'EOF'
{
  "name": "acme",
  "private": true,
  "workspaces": ["packages/*"]
}
EOF

$ cat > packages/util/package.json <<'EOF'
{
  "name": "@acme/util",
  "version": "1.0.0",
  "main": "index.js",
  "exports": "./index.js"
}
EOF

$ cat > packages/util/index.js <<'EOF'
export function double(n) {
  return n * 2
}
EOF
```

Now the `app` package. Its `dependencies` name `@acme/util` at the version the sibling declares, and its code imports the sibling by name — exactly as it would a package from the registry:

```console runnable
$ cat > packages/app/package.json <<'EOF'
{
  "name": "@acme/app",
  "version": "1.0.0",
  "type": "module",
  "dependencies": {
    "@acme/util": "1.0.0"
  }
}
EOF

$ cat > packages/app/index.js <<'EOF'
import { double } from "@acme/util"

console.log(double(21))
EOF
```

## One install links them

Everything so far is just files. The wiring happens on a single `npm install` run at the **root** — not in each package. npm reads the `workspaces` field, finds both packages, installs any external dependencies once at the root, and links the local packages so they resolve by name:

```console runnable
$ npm install

added 2 packages, and audited 5 packages in 1s

found 0 vulnerabilities
```

Now look at what the install did to the root `node_modules`. The `@acme` scope holds two entries, and they are not copies — they are symlinks pointing back at the source folders:

```console runnable
$ ls -l node_modules/@acme
```
```text
app -> ../../packages/app
util -> ../../packages/util
```

`node_modules/@acme/util` is a symlink to `packages/util`, and `@acme/app` to `packages/app`. This is the heart of a workspace: the "installed" package *is* the source folder. When `@acme/app` resolves `import "@acme/util"`, it follows the symlink straight to `packages/util/index.js` — the live source. Edit `double` and the change is in effect immediately, with no republish, no reinstall. Run the app and it calls its sibling:

```console runnable
$ node packages/app/index.js
42
```

`double(21)` resolved through the symlink to the real `@acme/util`, returned `42`, and the app printed it. Two packages, one repository, linked by one install — and nothing went near a registry.

```quiz
id: wsi-symlink
question: "After a root `npm install` in a workspace, how does `@acme/app` get at `@acme/util`?"
options:
  - text: "npm symlinks `node_modules/@acme/util` to the `packages/util` source folder, so the import resolves to the live source — no publish, no copy"
    correct: true
  - "npm downloads `@acme/util` from the registry into each package"
  - "Each package needs its own `npm install` to see the others"
  - "The app must import `../util/index.js` by relative path, not by name"
explain: "A workspace install links local packages: `node_modules/@acme/util` is a symlink to `packages/util`, not a registry download or a copy. The sibling imports by name and resolves to the live source, so edits are seen immediately. One install at the root wires up every package."
```

## When a monorepo earns its keep

A workspace is not free — it adds a layer of structure, and for a single package it is pure overhead. It earns its place when you have several packages that change together: a library and its plugins, a shared `core` used by a web app and a CLI, a design system consumed by several products. Keeping them in one repo means one install, one place to run the tests, and atomic changes — you edit `core` and its consumer in the same commit, and nothing is ever out of sync against a half-published version.

TypeScript has its own machinery for this — **project references**, where each package's `tsconfig.json` lists the packages it depends on so the compiler builds them in order and checks across the boundaries. That, and the tools that drive larger monorepos, is [[project-references-and-monorepos]]. This lesson is the npm half: the `workspaces` field, the one root install, and the symlinks that make a sibling importable by name.

```mistakes
- **Running `npm install` inside a package instead of the root.** The linking happens from the root, where the `workspaces` field lives. Install there; it covers every package.
- **Giving the root a `version` and publishing it.** The root is a container — mark it `"private": true`. Each real package under it has its own version.
- **Depending on a sibling by relative path instead of its name.** Import `@acme/util`, not `../util`. The name resolves through the symlink and survives the package moving.
- **Expecting a sibling to update without being linked.** Only a workspace install (or an equivalent) creates the symlink. Add the package to `workspaces` and reinstall, or the import resolves to nothing.
- **Reaching for a monorepo for one package.** The structure is overhead until you have packages that change together. A single package stays a single package.
```

## Practice

```task
id: wsi-two-package
title: Link two packages in a workspace
goal: |
  Work in `~/lab/the-project-layout/ws-task`. Build a workspace whose root `package.json` is private and declares `workspaces: ["packages/*"]`. Under `packages`, make a `@acme/greet` package exporting a `hello()` function that returns `"hi"`, and a `@acme/main` package (type module) that depends on `@acme/greet`, imports `hello`, and prints its result.

  Run `npm install` at the root, then `node packages/main/index.js`. It must print:

  ```
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/ws-task/packages/greet /home/learner/lab/the-project-layout/ws-task/packages/main
hints:
  - 'The root manifest has `"private": true` and `"workspaces": ["packages/*"]`, no version.'
  - "`@acme/main`'s `dependencies` name `@acme/greet` at its declared version; the import uses the name `@acme/greet`."
  - 'Run `npm install` at the root (not inside a package) so the symlinks are created.'
checks:
  - name: The root declares the workspace
    run: cd /home/learner/lab/the-project-layout/ws-task && node -e "const p=require('./package.json'); console.log((p.private===true)&&Array.isArray(p.workspaces))"
    expect: 'true'
  - name: The install linked the sibling as a symlink
    run: cd /home/learner/lab/the-project-layout/ws-task && npm install >/dev/null 2>&1 && test -L node_modules/@acme/greet && echo linked
    expect: linked
  - name: The dependent package runs and resolves its sibling
    run: cd /home/learner/lab/the-project-layout/ws-task && node packages/main/index.js
    expect: hi
solution: |
  mkdir -p ~/lab/the-project-layout/ws-task/packages/greet ~/lab/the-project-layout/ws-task/packages/main
  cd ~/lab/the-project-layout/ws-task
  cat > package.json <<'EOF'
  {
    "name": "acme-task",
    "private": true,
    "workspaces": ["packages/*"]
  }
  EOF
  cat > packages/greet/package.json <<'EOF'
  {
    "name": "@acme/greet",
    "version": "1.0.0",
    "main": "index.js",
    "exports": "./index.js"
  }
  EOF
  cat > packages/greet/index.js <<'EOF'
  export function hello() {
    return "hi"
  }
  EOF
  cat > packages/main/package.json <<'EOF'
  {
    "name": "@acme/main",
    "version": "1.0.0",
    "type": "module",
    "dependencies": {
      "@acme/greet": "1.0.0"
    }
  }
  EOF
  cat > packages/main/index.js <<'EOF'
  import { hello } from "@acme/greet"

  console.log(hello())
  EOF
  npm install
  node packages/main/index.js
```
