---
id: the-exports-field
title: "The exports field"
summary: "The `exports` field is the modern replacement for `main`. It maps public subpaths to the files behind them, and it has two powers that `main` never had. It encapsulates, because a file that you do not list cannot be imported, so the internals of your package stay private. It is also conditional, because the same subpath can resolve to a different file for `import`, for `require` and for `types`. This lesson builds a package with an `exports` map and imports its entry and a subpath. It watches Node refuse a deep import of an unlisted file with `ERR_PACKAGE_PATH_NOT_EXPORTED` and lays out the conditions that the resolver matches."
minutes: 26
objectives:
  - "Define the entry point of a package with the `exports` map instead of `main`"
  - "Expose extra entry points as named subpaths"
  - "Explain that `exports` encapsulates, so unlisted files cannot be imported"
  - "Read a conditional `exports` entry with `import`, `require` and `types`"
  - "Recognize `ERR_PACKAGE_PATH_NOT_EXPORTED` and what causes it"
sources:
  - title: "Node.js: Packages, exports"
    url: https://nodejs.org/api/packages.html#exports
  - title: "npm Docs: package.json exports"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#exports
  - title: "TypeScript Handbook: Modules Reference, package.json exports"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-exports
resources:
  - title: "Node.js: Conditional Exports"
    url: https://nodejs.org/api/packages.html#conditional-exports
    kind: docs
    note: "The condition names that the resolver matches, such as `import`, `require`, `types`, `node` and `default`, and the rule that the first match wins, which is why `types` and `default` go where they do."
  - title: "Node.js: Package Entry Points"
    url: https://nodejs.org/api/packages.html#package-entry-points
    kind: reference
    note: "The full grammar of the `exports` map. It covers the string shorthand, the `.` main entry, named subpaths and the guarantee that an unlisted path cannot be reached."
---

## From main to exports

`main` names one file and says nothing about the rest of the package. Every other file can still be imported by its path, whether you meant it to be public or not. The `exports` field fixes both problems. It is a map, where each key is a public subpath and each value is the file that the subpath resolves to. When `exports` is present, it is the only way in, and a path that is not in the map cannot be imported at all.

The simplest `exports` is a single string, which works like `main` but is stricter:

```console
{
  "name": "mathkit",
  "version": "1.0.0",
  "type": "module",
  "exports": "./index.js"
}
```

That exposes `import "mathkit"` and nothing else. The object form is where `exports` starts to pay off.

## Entry and subpaths

Give `exports` an object, and each key is a subpath. The `.` key is the main entry of the package, the file that `import "mathkit"` resolves to. Any other key, written as a relative path, becomes a subpath that can be imported, such as `import "mathkit/round"`:

```console runnable
$ mkdir -p ~/lab/the-project-layout/exports-demo/node_modules/mathkit

$ cd ~/lab/the-project-layout/exports-demo

$ cat > node_modules/mathkit/package.json <<'EOF'
{
  "name": "mathkit",
  "version": "1.0.0",
  "type": "module",
  "exports": {
    ".": "./index.js",
    "./round": "./round.js"
  }
}
EOF

$ cat > node_modules/mathkit/index.js <<'EOF'
export function add(a, b) {
  return a + b
}
EOF

$ cat > node_modules/mathkit/round.js <<'EOF'
export function round(n) {
  return Math.round(n)
}
EOF
```

These commands print nothing. They write the manifest and two modules into `node_modules/mathkit`, as if the package had been installed. Now a project imports the main entry and the `round` subpath, and both resolve through the map:

```console runnable
$ cat > package.json <<'EOF'
{
  "name": "exports-demo",
  "version": "1.0.0",
  "type": "module"
}
EOF

$ cat > ok.js <<'EOF'
import { add } from "mathkit"
import { round } from "mathkit/round"

console.log(add(2, 3), round(4.6))
EOF

$ node ok.js
5 5
```

`add(2, 3)` gives the first `5`, and `round(4.6)` gives the second. `import "mathkit"` matched the `.` key and loaded `index.js`, and `import "mathkit/round"` matched the `./round` key and loaded `round.js`. The specifier `mathkit/round` does not include the `.js` extension or the real file name. The map translates the public name to the private file, so you can rename `round.js` to anything without breaking the projects that import it, as long as the key stays `./round`.

## exports encapsulates

This is the power that `main` never had. The package gets a third file, `internal.js`, that the map does not list. Try to import it:

```console runnable
$ cat > node_modules/mathkit/internal.js <<'EOF'
export const SECRET = 42
EOF

$ cat > blocked.js <<'EOF'
import { SECRET } from "mathkit/internal.js"

console.log(SECRET)
EOF

$ node blocked.js
```
```text
node:internal/modules/esm/resolve:315
  return new ERR_PACKAGE_PATH_NOT_EXPORTED(
         ^

Error [ERR_PACKAGE_PATH_NOT_EXPORTED]: Package subpath './internal.js' is not defined by "exports" in /home/learner/lab/the-project-layout/exports-demo/node_modules/mathkit/package.json imported from /home/learner/lab/the-project-layout/exports-demo/blocked.js
    at exportsNotFound (node:internal/modules/esm/resolve:315:10)
    at packageExportsResolve (node:internal/modules/esm/resolve:663:9)
    at packageResolve (node:internal/modules/esm/resolve:792:12)
    at moduleResolve (node:internal/modules/esm/resolve:873:18)
    at defaultResolve (node:internal/modules/esm/resolve:1006:11)
    at #cachedDefaultResolve (node:internal/modules/esm/loader:705:20)
    at #resolveAndMaybeBlockOnLoaderThread (node:internal/modules/esm/loader:725:38)
    at ModuleLoader.resolveSync (node:internal/modules/esm/loader:763:56)
    at #resolve (node:internal/modules/esm/loader:687:17)
    at ModuleLoader.getOrCreateModuleJob (node:internal/modules/esm/loader:607:35) {
  code: 'ERR_PACKAGE_PATH_NOT_EXPORTED'
}

Node.js v24.22.2
```

The first three lines show the line inside the resolver of Node that created the error. The `Error` line is the one to read. It names the subpath, `./internal.js`, the `package.json` whose `exports` does not define it and the file that tried to import it. The `at` lines are the resolver stack, the `code` field repeats the error code for a program that catches it, and the last line names the Node version. `internal.js` exists on disk, right beside the files that do resolve, but the `exports` map does not list it, so Node refuses. The internals of the package are private, and other code can reach only what you chose to expose. This is encapsulation, and it is the main reason to prefer `exports` over `main`. You decide the public surface, and the resolver enforces it.

```quiz
id: exf-encapsulation
question: "A package has an `exports` map listing `.` and `./round`. Some code writes `import \"that-package/helpers.js\"`, and the file `helpers.js` exists in the package. What happens?"
options:
  - text: "`ERR_PACKAGE_PATH_NOT_EXPORTED`, because a path not listed in `exports` cannot be imported, even though the file exists"
    correct: true
  - "It resolves, because the file exists on disk"
  - "It resolves only if `helpers.js` has an `export`, because the resolver reads the file"
  - "It resolves with a deprecation warning, because deep imports still work for now"
explain: "When `exports` is present, it is the complete list of what can be imported. A file that exists but is not listed is encapsulated, and the resolver refuses it with `ERR_PACKAGE_PATH_NOT_EXPORTED`. That privacy is the main point of `exports` over `main`."
```

## Conditions: one subpath, several files

The second power is conditions. Instead of a plain string, the value of a subpath can be an object whose keys are *condition names*, and the resolver picks the first one that matches how the package is being loaded. These are the common conditions:

- `import` matches when the package is loaded with `import`, as an ES module.
- `require` matches when it is loaded with `require`, as CommonJS.
- `types` matches for the TypeScript compiler, which uses it to find the `.d.ts`.
- `default` is the fallback that always matches, listed last.

```console
{
  "name": "mathkit",
  "version": "1.0.0",
  "exports": {
    ".": {
      "types": "./index.d.ts",
      "import": "./index.mjs",
      "require": "./index.cjs"
    }
  }
}
```

With this map, `import "mathkit"` gets `index.mjs`, `require("mathkit")` gets `index.cjs` and `tsc` reads `index.d.ts`, all from the one `.` entry. This is how a package ships both module formats under a single name, the *dual package* pattern that [[building-and-bundling]] builds in full. Two rules matter. The resolver takes the first matching condition, so order them from most specific to least. And `types` must come first of all, because the compiler needs to match it before a runtime condition does. [[module-resolution]] covers how the compiler walks these conditions.

```quiz
id: exf-condition-order
question: "In a conditional `exports` entry, where must the `types` condition go, and why?"
options:
  - text: "First, because the first matching condition wins, and `import` would also match for the compiler"
    correct: true
  - "Last, because `types` is the fallback when no runtime condition matches"
  - "Anywhere, because the compiler always finds `types`"
  - "In a map of its own, because it must be the only condition"
explain: "Conditional `exports` takes the first match. `import` and `require` would also match for the compiler, so `types` has to come before them, so that the compiler resolves the declaration file rather than a runtime file. `default`, the fallback, goes last."
```

```mistakes
- **Thinking a file can be imported because it exists.** With `exports` present, only listed subpaths resolve, and everything else is `ERR_PACKAGE_PATH_NOT_EXPORTED`. Add the path to the map to expose it.
- **Putting `default` or a runtime condition before `types`.** The first match wins, so `types` must come before `import` and `require`, and `default` must be last.
- **Writing the real file name in the import.** The specifier must match a key. `import "pkg/round"` matches the `./round` key, not a `round.js` on disk.
- **Adding `exports` without updating old deep imports.** Adding `exports` is a breaking change, because paths that resolved through the files of the package before now need a matching key.
```

## Practice

```task
id: exf-build-map
title: Expose two entries and keep one private
goal: |
  Work in `~/lab/the-project-layout/exports-task`. Build a package `toolbox` under `node_modules/toolbox` with an `exports` map. The main entry `.` points to `index.js`, which exports `greet`, and the subpath `./shout` points to `shout.js`, which exports `shout`. A third file, `secret.js`, stays out of the map.

  Then write `use.js` that imports `greet` from `toolbox` and `shout` from `toolbox/shout` and prints their results on one line.

  One check reads the keys of the `exports` map, which must be `.` and `./shout`. Another makes sure that `secret` does not appear in the map. A third runs `node use.js`, which must print exactly:

  ```
  hi HI!
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/exports-task/node_modules/toolbox
hints:
  - 'The `exports` object maps `"."` and `"./shout"` to their files. Do not list `secret.js`.'
  - 'An import specifier uses the public name, `toolbox/shout`, not the file name.'
  - 'Make `greet()` return `"hi"` and `shout()` return `"HI!"`, and then print `greet(), shout()`.'
checks:
  - name: The exports map lists the two public entries
    run: cd /home/learner/lab/the-project-layout/exports-task && node -e "const e=require('./node_modules/toolbox/package.json').exports; console.log(Object.keys(e).sort().join(','))"
    expect: .,./shout
  - name: secret.js is not in the exports map
    run: cd /home/learner/lab/the-project-layout/exports-task && node -e "const e=require('./node_modules/toolbox/package.json').exports; console.log(JSON.stringify(e).includes('secret'))"
    expect: 'false'
  - name: The importing file resolves both public entries
    run: cd /home/learner/lab/the-project-layout/exports-task && node use.js
    expect: hi HI!
solution: |
  mkdir -p ~/lab/the-project-layout/exports-task/node_modules/toolbox
  cd ~/lab/the-project-layout/exports-task
  cat > node_modules/toolbox/package.json <<'EOF'
  {
    "name": "toolbox",
    "version": "1.0.0",
    "type": "module",
    "exports": {
      ".": "./index.js",
      "./shout": "./shout.js"
    }
  }
  EOF
  cat > node_modules/toolbox/index.js <<'EOF'
  export function greet() {
    return "hi"
  }
  EOF
  cat > node_modules/toolbox/shout.js <<'EOF'
  export function shout() {
    return "HI!"
  }
  EOF
  cat > node_modules/toolbox/secret.js <<'EOF'
  export const SECRET = 42
  EOF
  cat > package.json <<'EOF'
  {
    "name": "exports-task",
    "version": "1.0.0",
    "type": "module"
  }
  EOF
  cat > use.js <<'EOF'
  import { greet } from "toolbox"
  import { shout } from "toolbox/shout"

  console.log(greet(), shout())
  EOF
  node use.js
```
