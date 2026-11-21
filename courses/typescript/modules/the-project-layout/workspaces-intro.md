---
id: workspaces-intro
title: "Workspaces, a first look"
summary: "A workspace is several packages kept in one repository and installed together. A root `package.json` with a `workspaces` field lists the package folders, and one `npm install` at the root links them, so that a package can import its sibling by name. The sibling is not downloaded from the registry. npm symlinks it into `node_modules`, so an edit in one package is seen by the other with no republish. This lesson builds a workspace with two packages, runs the install, reads the symlinks that it creates and runs code in one package that imports the other."
minutes: 24
objectives:
  - "Define a workspace with a root `package.json` and the `workspaces` field"
  - "Install every package together with one root `npm install`"
  - "Explain how npm symlinks a workspace package into `node_modules`"
  - "Import one workspace package from another by its name"
  - "Recognize when a monorepo is worth its cost"
sources:
  - title: "npm Docs: workspaces"
    url: https://docs.npmjs.com/cli/v10/using-npm/workspaces
  - title: "npm Docs: package.json workspaces"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#workspaces
  - title: "Node.js: Package Entry Points"
    url: https://nodejs.org/api/packages.html#package-entry-points
resources:
  - title: "npm Docs: npm install, Workspaces"
    url: https://docs.npmjs.com/cli/v10/commands/npm-install#workspaces
    kind: docs
    note: "How a single root install resolves every workspace package at once, hoists shared dependencies and symlinks each local package into the root `node_modules`, so that siblings resolve by name."
  - title: "TypeScript Handbook: Project References"
    url: https://www.typescriptlang.org/docs/handbook/project-references.html
    kind: reference
    note: "The TypeScript side of a monorepo. `references` in a tsconfig lets the compiler build packages in dependency order, and a later module of this course covers it."
---

## Many packages, one repository

So far, a package has been one folder with one `package.json`. A *workspace*, or monorepo, is several packages that live in one repository and are installed and managed together. Instead of publishing each one and installing it into the others, you keep them side by side, such as a `ui` package, a `core` package and a `cli` that uses both. npm connects them locally, so a change in `core` is visible to `cli` at once, with no publish step in between.

The setup is a root `package.json` with a `workspaces` field, an array of the folders or globs that hold the packages. The root itself is usually `"private": true`, because it is a container, not something you publish.

```console
{
  "name": "acme",
  "private": true,
  "workspaces": ["packages/*"]
}
```

`"packages/*"` means that every direct subfolder of `packages` with its own `package.json` is a workspace package. The root has no `version` and ships nowhere. It exists to tie the packages together.

## Build the workspace

Here is a workspace with two packages. `@acme/util` exports a function, and `@acme/app` depends on it and calls it. Build the root and both packages:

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
  "type": "module",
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

These commands print nothing. The `util` manifest sets `"type": "module"`, because its `index.js` uses `export`, and the first lesson of this module showed the warning that Node prints without it. Now the `app` package. Its `dependencies` name `@acme/util` at the version that the sibling declares, and its code imports the sibling by name, as it would import a package from the registry:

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

Everything so far is plain files. The linking happens on a single `npm install` at the root, not in each package. npm reads the `workspaces` field, finds both packages, installs any external dependencies once at the root and links the local packages, so that they resolve by name:

```console runnable
$ npm install

added 2 packages, and audited 5 packages in 1s

found 0 vulnerabilities
```

The output starts with a blank line. npm added 2 packages, which are the two links. The audit counts 5 entries, which are the root, the two package folders and the two links to them. They are all local, so the audit found no vulnerabilities. The time varies from run to run. The install also wrote a `package-lock.json` at the root. Now look at what the install did to the root `node_modules`. The `@acme` scope holds two entries, and they are not copies. They are symlinks, and `readlink` prints where each one points:

```console runnable
$ readlink node_modules/@acme/app node_modules/@acme/util
../../packages/app
../../packages/util
```

Each target is a relative path from `node_modules/@acme` back up to a source folder. `node_modules/@acme/util` points to `packages/util`, and `node_modules/@acme/app` points to `packages/app`. In a workspace, the installed package is the source folder itself. When `@acme/app` resolves `import "@acme/util"`, it follows the symlink to `packages/util/index.js`, the live source. Edit `double`, and the change takes effect at once, with no republish and no reinstall. Run the app, and it calls its sibling:

```console runnable
$ node packages/app/index.js
42
```

`double(21)` resolved through the symlink to the real `@acme/util` and returned `42`, and the app printed it. Two packages in one repository were linked by one install, and nothing went near a registry.

```quiz
id: wsi-symlink
question: "After a root `npm install` in a workspace, how does `@acme/app` reach `@acme/util`?"
options:
  - text: "Through a symlink, because npm links `node_modules/@acme/util` to the `packages/util` source folder"
    correct: true
  - "Through a download, because npm fetches `@acme/util` from the registry into each package"
  - "Through separate installs, because each package needs its own `npm install` to see the others"
  - "Through a relative path, because the app must import `../util/index.js`"
explain: "A workspace install links local packages. `node_modules/@acme/util` is a symlink to `packages/util`, not a download from the registry or a copy. The sibling is imported by name and resolves to the live source, so edits are seen at once. One install at the root links every package."
```

## When a monorepo is worth it

A workspace is not free. It adds a layer of structure, and for a single package, it is pure overhead. It pays off when you have several packages that change together, such as a library and its plugins, a shared `core` used by a web app and a CLI or a design system used by several products. Keeping them in one repository means one install, one place to run the tests and atomic changes. You edit `core` and the code that uses it in the same commit, and nothing is ever out of step with a half-published version.

TypeScript has its own machinery for this, called *project references*. The `tsconfig.json` of each package lists the packages that it depends on, so the compiler builds them in order and checks across the boundaries. [[project-references-and-monorepos]] covers that and the tools that drive larger monorepos. This lesson is the npm half, with the `workspaces` field, the one root install and the symlinks that let code import a sibling by name.

```mistakes
- **Running `npm install` inside a package instead of the root.** The linking happens from the root, where the `workspaces` field lives. Install there, and it covers every package.
- **Giving the root a `version` and publishing it.** The root is a container. Mark it `"private": true`. Each real package under it has its own version.
- **Depending on a sibling by relative path instead of its name.** Import `@acme/util`, not `../util`. The name resolves through the symlink and keeps working when the package moves.
- **Expecting a sibling to update without being linked.** Only a workspace install, or something like it, creates the symlink. Add the package to `workspaces` and reinstall, or the import resolves to nothing.
- **Reaching for a monorepo for one package.** The structure is overhead until you have packages that change together. A single package stays a single package.
```

## Practice

```task
id: wsi-two-package
title: Link two packages in a workspace
goal: |
  Work in `~/lab/the-project-layout/ws-task`. Build a workspace whose root `package.json` is private and declares `workspaces: ["packages/*"]`. Under `packages`, make a `@acme/greet` package that exports a `hello()` function returning `"hi"`. Then make a `@acme/main` package with `"type": "module"` that depends on `@acme/greet`, imports `hello` and prints its result. Run `npm install` at the root.

  One check reads the root manifest and makes sure that it is private and has a `workspaces` array. Another runs `npm install` and makes sure that `node_modules/@acme/greet` is a symlink. A third runs `node packages/main/index.js`, which must print exactly:

  ```
  hi
  ```

  If `@acme/greet` has no `type` field, Node also prints a `MODULE_TYPELESS_PACKAGE_JSON` warning before `hi`. The check reads only the standard output, so the warning does not fail it, but `"type": "module"` in that manifest removes it.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/ws-task/packages/greet /home/learner/lab/the-project-layout/ws-task/packages/main
hints:
  - 'The root manifest has `"private": true` and `"workspaces": ["packages/*"]`, and no version.'
  - 'The `dependencies` of `@acme/main` name `@acme/greet` at its declared version, and the import uses the name `@acme/greet`.'
  - 'Run `npm install` at the root, not inside a package, so that the symlinks are created.'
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
