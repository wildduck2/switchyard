---
id: conditions-and-exports
title: "Conditions and exports"
summary: "A package's `exports` field is a tiny routing table: it maps the names you import to real files, and picks among them by *condition* — `types` for the compiler, `import` for an ESM consumer, `require` for a CommonJS one. This lesson builds a package with an `exports` map, watches the compiler resolve through the `types` condition, reads the `--traceResolution` log that proves which condition matched, and sees the encapsulation that makes a file the map does not list unreachable even though it is right there on disk."
minutes: 27
objectives:
  - "Read an `exports` map and its conditional sub-objects"
  - "Explain the `types`, `import`, `require` and `default` conditions and their order"
  - "Resolve an import through an `exports` map and confirm it with `--traceResolution`"
  - "See that `exports` encapsulates: a file not listed is not importable"
  - "Know that condition order is significant and `types` must come first"
sources:
  - title: "Node.js: Packages — conditional exports"
    url: https://nodejs.org/api/packages.html#conditional-exports
  - title: "TypeScript Handbook: Modules reference — the exports field"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-exports
  - title: "TypeScript 4.7 release notes: package.json exports"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-7.html#packagejson-exports-imports-and-self-referencing
resources:
  - title: "Node.js: Packages — the types condition"
    url: https://nodejs.org/api/packages.html#community-conditions-definitions
    kind: reference
    note: "The registry of community conditions, including how `types` is understood by type-aware tools. Background for why the compiler reads a condition Node itself ignores."
  - title: "TypeScript: resolvePackageJsonExports"
    url: https://www.typescriptlang.org/tsconfig/#resolvePackageJsonExports
    kind: docs
    note: "The flag that turns `exports` resolution on and off. Under the Node and bundler modes it is on by default, which is why this lesson's map takes effect."
---

## A map from names to files

When a package declares an `exports` field in its `package.json`, it stops being a loose folder of files and becomes a package with a defined front door. `exports` maps the specifier a consumer writes — the bare `"greet"`, or a subpath like `"greet/utils"` — to an actual file, and it can choose that file by **condition**: a different target depending on who is asking.

The most common conditions are four:

| Condition | Who matches it |
|-----------|----------------|
| `types` | A type-aware tool — the TypeScript compiler, reading your `.d.ts` |
| `import` | A consumer using an ESM `import` |
| `require` | A consumer using CommonJS `require` |
| `default` | The fallback when nothing more specific matched |

Build a package that uses them. We lay a tiny `greet` package out under `node_modules` by hand — exactly the shape an installed dependency would have — with an `exports` map that sends the compiler to a `.d.ts` and an ESM consumer to a `.js`:

```console runnable
$ mkdir -p ~/lab/module-resolution/conditions/node_modules/greet

$ cd ~/lab/module-resolution/conditions

$ cat > package.json <<'EOF'
{ "name": "cond-demo", "type": "module" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "noEmit": true
  }
}
EOF

$ cat > node_modules/greet/package.json <<'EOF'
{
  "name": "greet",
  "version": "1.0.0",
  "type": "module",
  "exports": {
    ".": {
      "types": "./index.d.ts",
      "import": "./index.js"
    }
  }
}
EOF

$ cat > node_modules/greet/index.d.ts <<'EOF'
export declare function greet(name: string): string
EOF

$ cat > node_modules/greet/index.js <<'EOF'
export function greet(name) {
  return "hello, " + name
}
EOF

$ cat > main.ts <<'EOF'
import { greet } from "greet"
console.log(greet("switchyard"))
EOF

$ tsc

$ echo "exit $?"
exit 0

$ tsx main.ts
hello, switchyard
```

The import `"greet"` resolves. The compiler read `greet`'s `exports` map, matched the `.` entry, and — being a type-aware tool — took the `types` target, `./index.d.ts`, to type-check against. At runtime `tsx` matched the `import` condition and loaded `./index.js`, printing `hello, switchyard`. One map, two consumers, each routed to the file meant for it.

## Reading the resolution with --traceResolution

You do not have to take that on faith. `tsc --traceResolution` prints exactly how the compiler found each module, and for `greet` it names the condition it matched. The output is long and full of absolute paths, so here are the lines that matter:

```console
$ tsc --traceResolution
...
======== Resolving module 'greet' from '.../conditions/main.ts'. ========
Resolving in ESM mode with conditions 'import', 'types', 'node'.
Loading module 'greet' from 'node_modules' folder, target file types: TypeScript, JavaScript, Declaration, JSON.
Found 'package.json' at '.../conditions/node_modules/greet/package.json'.
Entering conditional exports.
Matched 'exports' condition 'types'.
Using 'exports' subpath '.' with target './index.d.ts'.
Resolved under condition 'types'.
Exiting conditional exports.
======== Module name 'greet' was successfully resolved to '.../node_modules/greet/index.d.ts' with Package ID 'greet/index.d.ts@1.0.0'. ========
```

Read top to bottom, that is the whole algorithm narrated: the compiler resolves in ESM mode, offering the conditions `import`, `types`, `node`; it finds `greet`'s `package.json`, enters the conditional exports, matches `types`, and resolves to `index.d.ts`. When a resolution puzzles you, this log is the first place to look — the debugging lesson at the end of the module returns to it.

```quiz
id: ce-which-condition
question: "A package's `exports` lists both a `types` and an `import` target. Which does `tsc` use when type-checking?"
options:
  - text: "The `types` target — it is the type-aware consumer, so it takes the declarations"
    correct: true
  - "The `import` target, because the code uses `import`"
  - "Both, merging them"
  - "`default`, always"
explain: "`tsc` matches the `types` condition to find the declarations to check against. The `import`/`require` targets are for the runtime consumer. `--traceResolution` shows the compiler matching `types` explicitly."
```

## Order matters, and types comes first

Conditions in an `exports` object are tried **in the order they are written**, and the first match wins. That makes the order a real decision, and it has one firm rule for TypeScript: the `types` condition must appear **before** `import`, `require` and `default`. If a broader condition like `import` is listed first, it matches before `types` is ever considered, and the compiler resolves to a `.js` file with no declarations — the types silently go missing.

So the healthy shape is always `types` first:

```console
"exports": {
  ".": {
    "types": "./index.d.ts",
    "import": "./index.js",
    "require": "./index.cjs",
    "default": "./index.js"
  }
}
```

`default` sits last as the catch-all. A consumer that matched none of the earlier conditions lands there, which is why `default` should point at the most broadly compatible file.

## exports encapsulates

The `exports` map does not just route the names it lists — it **hides** everything it does not. Once a package has an `exports` field, a file that the map does not expose is not importable, even though it exists on disk. Add a real `secret.d.ts` to `greet` and try to reach it through a subpath the map never declared:

```console runnable
$ cd ~/lab/module-resolution/conditions

$ cat > node_modules/greet/secret.d.ts <<'EOF'
export declare const secret: string
EOF

$ cat > main.ts <<'EOF'
import { secret } from "greet/secret"
console.log(secret)
EOF

$ tsc
main.ts(1,24): error TS2307: Cannot find module 'greet/secret' or its corresponding type declarations.
```

`secret.d.ts` is right there in the package folder, but `greet/secret` is `TS2307` — not found. The `exports` map lists only `.`, so `.` is the only thing importable; the subpath is sealed off. This is the feature working as intended: a package author uses `exports` to publish a deliberate surface and keep internal files private, so consumers cannot reach past the front door into files that might change without warning. The [[publishing-a-package]] module returns to writing an `exports` map for a package of your own.

```mistakes
- **Listing `import` or `default` before `types`.** The first match wins, so a broad condition placed first steals the resolution and the declarations are never found. Put `types` first.
- **Expecting a deep file to be importable once `exports` exists.** `exports` encapsulates; only listed subpaths resolve. Reaching an unlisted file is `TS2307`, by design.
- **Pointing the `types` condition at a `.js` file.** It must point at a declaration (`.d.ts`) — that is the whole purpose of the condition.
- **Assuming the old `main`/`types` fields still win.** When `exports` is present it takes precedence over the legacy top-level `main` and `types` fields for any tool that reads it.
```

## Practice

```task
id: ce-build-exports
title: Route a package through an exports map
goal: |
  Work in `~/lab/module-resolution/exp`. Build an ESM project (`package.json` with `"type": "module"`, a `nodenext` `tsconfig.json`) and a hand-made package `node_modules/calc` with:

  - `package.json` whose `exports` maps `"."` to `{ "types": "./index.d.ts", "import": "./index.js" }`.
  - `index.d.ts` declaring `export declare function add(a: number, b: number): number`.
  - `index.js` implementing `add`.

  Then `main.ts` imports `add` from `"calc"` and prints `add(40, 2)`. It must type-check and print:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/exp/node_modules/calc
hints:
  - 'The `types` condition points at the `.d.ts`, `import` at the `.js`.'
  - 'Import the package by its bare name: `import { add } from "calc"`.'
  - 'Run it with `tsx main.ts`.'
checks:
  - name: It type-checks through the exports map
    run: 'cd /home/learner/lab/module-resolution/exp && tsc && echo clean'
    expect: clean
  - name: It resolves and runs
    run: cd /home/learner/lab/module-resolution/exp && tsx main.ts
    expect: '42'
solution: |
  cd ~/lab/module-resolution/exp
  cat > package.json <<'EOF'
  { "name": "exp", "type": "module" }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "noEmit": true
    }
  }
  EOF
  cat > node_modules/calc/package.json <<'EOF'
  {
    "name": "calc",
    "version": "1.0.0",
    "type": "module",
    "exports": { ".": { "types": "./index.d.ts", "import": "./index.js" } }
  }
  EOF
  cat > node_modules/calc/index.d.ts <<'EOF'
  export declare function add(a: number, b: number): number
  EOF
  cat > node_modules/calc/index.js <<'EOF'
  export function add(a, b) { return a + b }
  EOF
  cat > main.ts <<'EOF'
  import { add } from "calc"
  console.log(add(40, 2))
  EOF
  tsc && tsx main.ts
```

```task
id: ce-encapsulation
title: Watch exports hide a file
goal: |
  Still in `~/lab/module-resolution/exp`, add a real file `node_modules/calc/internal.d.ts` declaring `export declare const version: string`, but do NOT add it to the `exports` map. Change `main.ts` to `import { version } from "calc/internal"`. Confirm `tsc` reports `TS2307` — the file exists but the map does not expose it.
setup: |
  mkdir -p /home/learner/lab/module-resolution/exp/node_modules/calc
hints:
  - 'Leave the `exports` map listing only `"."`.'
  - 'The subpath `calc/internal` is not declared, so it is sealed off.'
  - 'Grep the compiler output for `TS2307`.'
checks:
  - name: The unlisted subpath is not importable
    run: 'cd /home/learner/lab/module-resolution/exp && tsc 2>&1 | grep -q TS2307 && echo ok'
    expect: ok
solution: |
  cd ~/lab/module-resolution/exp
  cat > node_modules/calc/internal.d.ts <<'EOF'
  export declare const version: string
  EOF
  cat > main.ts <<'EOF'
  import { version } from "calc/internal"
  console.log(version)
  EOF
  tsc
```
