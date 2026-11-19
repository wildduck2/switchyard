---
id: conditions-and-exports
title: "Conditions and exports"
summary: "The `exports` field of a package is a small routing table. It maps the names that you import to real files, and it picks among them by condition, such as `types` for the compiler, `import` for code that uses ESM and `require` for code that uses CommonJS. This lesson builds a package with an `exports` map, watches the compiler resolve through the `types` condition and reads the `--traceResolution` log that proves which condition matched. It also shows the encapsulation that makes a file unreachable when the map does not list it, even though it is right there on disk."
minutes: 27
objectives:
  - "Read an `exports` map and its conditional sub-objects"
  - "Explain the `types`, `import`, `require` and `default` conditions and their order"
  - "Resolve an import through an `exports` map and confirm it with `--traceResolution`"
  - "See that `exports` encapsulates, so a file that it does not list cannot be imported"
  - "Know that condition order matters and that `types` must come first"
sources:
  - title: "Node.js: Conditional exports"
    url: https://nodejs.org/api/packages.html#conditional-exports
  - title: "TypeScript Handbook: package.json exports"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#packagejson-exports
  - title: "TypeScript 4.7 Release Notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-7.html#packagejson-exports-imports-and-self-referencing
resources:
  - title: "Node.js: Community conditions definitions"
    url: https://nodejs.org/api/packages.html#community-conditions-definitions
    kind: reference
    note: "The list of community conditions, including `types`, which type-aware tools read. It explains why the compiler reads a condition that Node ignores."
  - title: "TSConfig Reference: resolvePackageJsonExports"
    url: https://www.typescriptlang.org/tsconfig/#resolvePackageJsonExports
    kind: docs
    note: "The flag that turns `exports` resolution on and off. It is on by default under the Node and bundler modes, which is why the map in this lesson takes effect."
---

## A map from names to files

When a package declares an `exports` field in its `package.json`, it stops being a loose folder of files and becomes a package with a defined front door. `exports` maps the specifier that importing code writes, such as the bare `"greet"` or a subpath like `"greet/utils"`, to a real file. It can choose that file by *condition*, which means a different target depending on who is asking.

Four conditions are the most common:

| Condition | Who matches it |
|-----------|----------------|
| `types` | A type-aware tool, such as the TypeScript compiler reading your `.d.ts` |
| `import` | Code that loads the package with an ESM `import` |
| `require` | Code that loads the package with CommonJS `require` |
| `default` | The fallback when nothing more specific matched |

Build a package that uses them. The commands lay out a small `greet` package under `node_modules` by hand, in the same shape as an installed dependency, with an `exports` map that sends the compiler to a `.d.ts` and an ESM import to a `.js`:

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

The commands before `tsc` print nothing. `tsc` prints nothing, `echo` prints `exit 0`, and `tsx` prints `hello, switchyard`. The import `"greet"` resolves. The compiler read the `exports` map of `greet`, matched the `.` entry and, because `types` comes first in it, took the `types` target, `./index.d.ts`, to type-check against. At runtime, `tsx` matched the `import` condition and loaded `./index.js`, which printed `hello, switchyard`. One map serves two readers, and each one is routed to the file meant for it.

## Reading the resolution with --traceResolution

You do not have to take that on faith. `tsc --traceResolution` prints how the compiler found each module, and for `greet` it names the condition that it matched. In the lab, it prints these lines:

```console
$ tsc --traceResolution
======== Resolving module 'greet' from '/home/learner/lab/module-resolution/conditions/main.ts'. ========
Explicitly specified module resolution kind: 'NodeNext'.
Resolving in ESM mode with conditions 'import', 'types', 'node'.
File '/home/learner/lab/module-resolution/conditions/package.json' exists according to earlier cached lookups.
Loading module 'greet' from 'node_modules' folder, target file types: TypeScript, JavaScript, Declaration, JSON.
Searching all ancestor node_modules directories for preferred extensions: TypeScript, Declaration.
Found 'package.json' at '/home/learner/lab/module-resolution/conditions/node_modules/greet/package.json'.
Entering conditional exports.
Matched 'exports' condition 'types'.
Using 'exports' subpath '.' with target './index.d.ts'.
File '/home/learner/lab/module-resolution/conditions/node_modules/greet/index.d.ts' exists - use it as a name resolution result.
'package.json' does not have a 'peerDependencies' field.
Resolved under condition 'types'.
Exiting conditional exports.
Resolving real path for '/home/learner/lab/module-resolution/conditions/node_modules/greet/index.d.ts', result '/home/learner/lab/module-resolution/conditions/node_modules/greet/index.d.ts'.
======== Module name 'greet' was successfully resolved to '/home/learner/lab/module-resolution/conditions/node_modules/greet/index.d.ts' with Package ID 'greet/index.d.ts@1.0.0'. ========
```

Read from top to bottom, the log narrates the whole algorithm:

- The first line names the import and the file that contains it. The second says that the strategy, `NodeNext`, came from `moduleResolution` in the config.
- `Resolving in ESM mode with conditions 'import', 'types', 'node'.` lists the conditions that the compiler accepts. `main.ts` is an ES module, so the compiler offers `import`, and it always offers `types` and `node`.
- The line about the project `package.json` says that the compiler already read that manifest, when it decided that `main.ts` is an ES module.
- `Loading module 'greet' from 'node_modules' folder` starts the package search. The compiler first looks for TypeScript files and declarations in every `node_modules` folder above the importing file, and it falls back to JavaScript only if that search fails.
- It finds the `package.json` of `greet`, enters the conditional exports and matches `types`, the first condition in the map that it accepts. The `exists` line confirms that `./index.d.ts` is on disk.
- The `peerDependencies` line is a check for peer packages, which `greet` does not declare.
- The last lines leave the conditional block, resolve any symlink in the path and report the result, with a package ID made of the file and the version, `greet/index.d.ts@1.0.0`.

When a resolution puzzles you, this log is the first place to look, and the last lesson of this module returns to it.

```quiz
id: ce-which-condition
question: "The `exports` of a package lists a `types` target first and an `import` target second. Which does `tsc` use when type-checking?"
options:
  - text: "The `types` target, because it is the first condition in the map that the compiler accepts"
    correct: true
  - "The `import` target, because the code uses `import`"
  - "Both, because the compiler merges them"
  - "`default`, because the compiler always uses the fallback"
explain: "`tsc` accepts `types` along with `import` and `node`, and the first condition in the map that it accepts wins. With `types` first, it takes the declarations. The `import` and `require` targets are for the runtime. `--traceResolution` shows the compiler matching `types`."
```

## Order matters, and types comes first

Conditions in an `exports` object are tried in the order that they are written, and the first match wins. That makes the order a real decision, and it has one firm rule for TypeScript, which is that `types` must appear before `import`, `require` and `default`. The compiler accepts `import` too, so a broad condition listed first can match before `types` is ever considered. To see it, move the real declarations to `types/index.d.ts`, leave an old `index.d.ts` from an earlier build beside `index.js`, and list `import` first:

```console runnable
$ cd ~/lab/module-resolution/conditions

$ mkdir -p node_modules/greet/types

$ cat > node_modules/greet/types/index.d.ts <<'EOF'
export declare function greet(name: string): string
EOF

$ cat > node_modules/greet/index.d.ts <<'EOF'
export declare function greet(): number
EOF

$ cat > node_modules/greet/package.json <<'EOF'
{
  "name": "greet",
  "version": "1.0.0",
  "type": "module",
  "exports": {
    ".": {
      "import": "./index.js",
      "types": "./types/index.d.ts"
    }
  }
}
EOF

$ tsc
main.ts(2,19): error TS2554: Expected 0 arguments, but got 1.
```

The commands before `tsc` print nothing. The compiler matched `import` first, and its target, `./index.js`, has an `index.d.ts` beside it. That old file says that `greet` takes no arguments, and the compiler used it without ever reaching `types`. So the call `greet("switchyard")` gets `TS2554` at `(2,19)`, the argument on line 2. Put `types` first:

```console runnable
$ cat > node_modules/greet/package.json <<'EOF'
{
  "name": "greet",
  "version": "1.0.0",
  "type": "module",
  "exports": {
    ".": {
      "types": "./types/index.d.ts",
      "import": "./index.js"
    }
  }
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`. Now `types` wins, and the compiler checks against `types/index.d.ts`. When the target of an earlier condition has no declarations beside it, the trace shows `Failed to resolve under condition 'import'.` and the compiler moves on to the next condition. So a wrong order can look harmless until a stray `.d.ts` appears. Node never reads `types` and takes the first condition that it matches at runtime.

So the healthy shape always puts `types` first:

```json
"exports": {
  ".": {
    "types": "./index.d.ts",
    "import": "./index.js",
    "require": "./index.cjs",
    "default": "./index.js"
  }
}
```

`default` sits last as the catch-all. Code that matched none of the earlier conditions lands there, which is why `default` should point at the most broadly compatible file.

## exports encapsulates

The `exports` map does not only route the names that it lists. It hides everything else. Once a package has an `exports` field, a file that the map does not expose cannot be imported, even though it exists on disk. Add a real `secret.d.ts` to `greet` and try to reach it through a subpath that the map never declared:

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

The commands before `tsc` print nothing. `secret.d.ts` is right there in the package folder, but `greet/secret` raises `TS2307` at `(1,24)`, the import string. The `exports` map lists only `.`, so `.` is the only thing that can be imported, and the subpath is sealed off. This is the feature working as intended. A package author uses `exports` to publish a deliberate surface and keep internal files private, so that importing code cannot reach past the front door into files that might change without warning. [[publishing-a-package]] returns to writing an `exports` map for a package of your own.

```mistakes
- **Listing `import` or `default` before `types`.** The first match wins, so a broad condition placed first can steal the resolution, and the compiler checks against whatever declarations sit beside the JavaScript. Put `types` first.
- **Expecting a deep file to be importable once `exports` exists.** `exports` encapsulates, and only listed subpaths resolve. Reaching a file that is not listed raises `TS2307`, by design.
- **Pointing the `types` condition at a `.js` file.** It must point at a declaration file, a `.d.ts`, because that is the purpose of the condition.
- **Assuming that the old `main` and `types` fields still win.** When `exports` is present, it takes precedence over the top-level `main` and `types` fields for any tool that reads it.
```

## Practice

```task
id: ce-build-exports
title: Route a package through an exports map
goal: |
  Work in `~/lab/module-resolution/exp`. Build an ESM project, with a `package.json` that has `"type": "module"` and a `tsconfig.json` that uses `nodenext`. Then build a package by hand in `node_modules/calc` with these files:

  - A `package.json` whose `exports` maps `"."` to `{ "types": "./index.d.ts", "import": "./index.js" }`.
  - An `index.d.ts` that declares `export declare function add(a: number, b: number): number`.
  - An `index.js` that implements `add`.

  Then write a `main.ts` that imports `add` from `"calc"` and prints `add(40, 2)`.

  One check runs `tsc && echo clean`, which must print `clean`. Another runs `tsx main.ts`, which must print exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/exp/node_modules/calc
hints:
  - 'The `types` condition points at the `.d.ts`, and `import` points at the `.js`.'
  - 'Import the package by its bare name, as in `import { add } from "calc"`.'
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
  Work in `~/lab/module-resolution/exp`, which still holds the project from the last task. Add a real file, `node_modules/calc/internal.d.ts`, that declares `export declare const version: string`, but do not add it to the `exports` map. Change `main.ts` to `import { version } from "calc/internal"`. The file exists, but the map does not expose it.

  One check runs `tsc` and looks for `TS2307` in its output.
setup: |
  mkdir -p /home/learner/lab/module-resolution/exp/node_modules/calc
hints:
  - 'Leave the `exports` map listing only `"."`.'
  - 'The subpath `calc/internal` is not declared, so it is sealed off.'
  - 'Search the compiler output for `TS2307` with `grep`.'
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
