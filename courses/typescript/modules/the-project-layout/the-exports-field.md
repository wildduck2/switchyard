---
id: the-exports-field
title: "The exports field"
summary: "The `exports` field is the modern replacement for `main`: a map from public subpaths to the files behind them, with two powers `main` never had. It *encapsulates* — a file you do not list cannot be imported, so your package's internals stay private — and it is *conditional* — the same subpath can resolve to a different file for `import`, for `require` and for `types`. This lesson builds a package with an `exports` map, imports its entry and a subpath, watches a deep import of an unlisted file get refused with `ERR_PACKAGE_PATH_NOT_EXPORTED`, and lays out the conditions the resolver matches."
minutes: 26
objectives:
  - "Define a package's entry point with the `exports` map instead of `main`"
  - "Expose extra entry points as named subpaths"
  - "Explain that `exports` encapsulates — unlisted files are not importable"
  - "Read a conditional `exports` entry with `import`, `require` and `types`"
  - "Recognize `ERR_PACKAGE_PATH_NOT_EXPORTED` and what causes it"
sources:
  - title: "Node.js: Packages — exports"
    url: https://nodejs.org/api/packages.html#exports
  - title: "npm docs: package.json exports"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#exports
  - title: "TypeScript Handbook: Modules reference — package.json exports"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-exports
resources:
  - title: "Node.js: Conditional exports"
    url: https://nodejs.org/api/packages.html#conditional-exports
    kind: docs
    note: "The condition names the resolver matches — `import`, `require`, `types`, `node`, `default` — and the order rule that the first match wins, which is why `types` and `default` go where they do."
  - title: "Node.js: Package entry points"
    url: https://nodejs.org/api/packages.html#package-entry-points
    kind: reference
    note: "The full grammar of the `exports` map: a string shorthand, the `.` main entry, named subpaths, and the encapsulation guarantee that an unlisted path is not reachable."
---

## From main to exports

`main` names one file and says nothing about the rest of the package — every other file stays importable by its path, whether you meant it to be public or not. The `exports` field fixes both halves of that. It is a map: each key is a public subpath, each value is the file it resolves to. If `exports` is present, it is the **only** way in — a path that is not in the map cannot be imported at all.

The simplest `exports` is a single string, equivalent to `main` but stricter:

```console
{
  "name": "mathkit",
  "version": "1.0.0",
  "type": "module",
  "exports": "./index.js"
}
```

That exposes `import "mathkit"` and nothing else. The object form is where it earns its place.

## Entry and subpaths

Give `exports` an object and each key is a subpath. The `.` key is the package's main entry — what `import "mathkit"` resolves to — and any other key, written as a relative path, becomes an importable subpath like `import "mathkit/round"`:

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

Now a consumer imports the main entry and the `round` subpath, and both resolve through the map:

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

`import "mathkit"` matched the `.` key and loaded `index.js`; `import "mathkit/round"` matched the `./round` key and loaded `round.js`. Notice the import specifier `mathkit/round` does **not** include the `.js` extension or the real filename — the map translates the public name to the private file, so you can rename `round.js` to anything without breaking consumers, as long as the key stays `./round`.

## exports encapsulates

Here is the power that `main` never had. The package has a third file, `internal.js`, that the map does not list. Try to import it:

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
node:internal/modules/esm/resolve:310
  return new ERR_PACKAGE_PATH_NOT_EXPORTED(
         ^

Error [ERR_PACKAGE_PATH_NOT_EXPORTED]: Package subpath './internal.js' is not defined by "exports" in /home/learner/lab/the-project-layout/exports-demo/node_modules/mathkit/package.json
    at exportsNotFound (node:internal/modules/esm/resolve:310:10)
```

`internal.js` exists on disk, right beside the files that do resolve, but because the `exports` map does not list it, Node refuses: `ERR_PACKAGE_PATH_NOT_EXPORTED`. The package's internals are genuinely private — consumers can reach only what you chose to expose. This is encapsulation, and it is the main reason to prefer `exports` over `main`: you decide the public surface, and the resolver enforces it.

```quiz
id: exf-encapsulation
question: "A package has an `exports` map listing `.` and `./round`. A consumer writes `import \"that-package/helpers.js\"`, and the file `helpers.js` exists in the package. What happens?"
options:
  - text: "`ERR_PACKAGE_PATH_NOT_EXPORTED` — a path not listed in `exports` is not importable, even though the file exists"
    correct: true
  - "It resolves, because the file exists on disk"
  - "It resolves only if `helpers.js` has an `export`"
  - "It resolves but prints a deprecation warning"
explain: "When `exports` is present it is the complete, exclusive list of what is importable. A file that exists but is not listed is encapsulated — the resolver refuses it with `ERR_PACKAGE_PATH_NOT_EXPORTED`. That privacy is the whole point of `exports` over `main`."
```

## Conditions: one subpath, several files

The second power is conditions. Instead of a plain string, a subpath's value can be an object whose keys are **condition names**, and the resolver picks the first one that matches how the package is being loaded. The common conditions:

- **`import`** — matched when the package is loaded with `import` (ES module).
- **`require`** — matched when it is loaded with `require` (CommonJS).
- **`types`** — matched by the TypeScript compiler, to find the `.d.ts`.
- **`default`** — the fallback that always matches, listed last.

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

With this map, a consumer who writes `import "mathkit"` gets `index.mjs`, one who writes `require("mathkit")` gets `index.cjs`, and `tsc` reads `index.d.ts` — all from the one `.` entry. This is how a package ships both module formats from a single name, the **dual-package** pattern that [[building-and-bundling]] builds in full. Two rules matter: the resolver takes the **first** matching condition, so order them most-specific first; and `types` must come first of all, because the compiler needs to match it before a runtime condition does. How the compiler itself walks these conditions is the subject of [[module-resolution]].

```quiz
id: exf-condition-order
question: "In a conditional `exports` entry, where must the `types` condition go, and why?"
options:
  - text: "First — the resolver takes the first matching condition, and the compiler must reach `types` before a runtime condition like `import` matches"
    correct: true
  - "Last — `types` is the fallback when no runtime condition matches"
  - "Order does not matter; the compiler always finds `types`"
  - "It must be the only condition, in its own map"
explain: "Conditional `exports` is first-match-wins. Because `import`/`require` would also match for the compiler, `types` has to be listed before them so the compiler resolves the declaration rather than a runtime file. `default`, the catch-all, goes last."
```

```mistakes
- **Thinking a file is importable because it exists.** With `exports` present, only listed subpaths resolve; everything else is `ERR_PACKAGE_PATH_NOT_EXPORTED`. Add the path to the map to expose it.
- **Putting `default` or a runtime condition before `types`.** First match wins, so `types` must precede `import`/`require`, and `default` must be last.
- **Writing the real filename in the import.** The key is the public name; `import "pkg/round"` matches the `./round` key, not a `round.js` on disk. Keep the extension out of the specifier.
- **Adding `exports` but leaving old deep imports in consumers.** Turning on `exports` is a breaking change — paths that worked via `main`-era resolution now need a matching key.
```

## Practice

```task
id: exf-build-map
title: Expose two entries and keep one private
goal: |
  Work in `~/lab/the-project-layout/exports-task`. Build a package `toolbox` under `node_modules/toolbox` with an `exports` map that exposes the main entry `.` (→ `index.js`, exporting `greet`) and a subpath `./shout` (→ `shout.js`, exporting `shout`), while a third file `secret.js` is left out of the map.

  Then write `use.js` that imports `greet` from `toolbox` and `shout` from `toolbox/shout`, and prints their results on one line. Running it must print exactly:

  ```
  hi HI!
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/exports-task/node_modules/toolbox
hints:
  - 'The `exports` object maps `"."` and `"./shout"` to their files; do not list `secret.js`.'
  - 'An import specifier uses the public name (`toolbox/shout`), not the filename.'
  - 'Make `greet()` return `"hi"` and `shout()` return `"HI!"`, then print `greet(), shout()`.'
checks:
  - name: The exports map lists the two public entries
    run: cd /home/learner/lab/the-project-layout/exports-task && node -e "const e=require('./node_modules/toolbox/package.json').exports; console.log(Object.keys(e).sort().join(','))"
    expect: .,./shout
  - name: secret.js is not in the exports map
    run: cd /home/learner/lab/the-project-layout/exports-task && node -e "const e=require('./node_modules/toolbox/package.json').exports; console.log(JSON.stringify(e).includes('secret'))"
    expect: 'false'
  - name: The consumer resolves both public entries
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
