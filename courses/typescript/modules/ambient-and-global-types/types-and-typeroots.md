---
id: types-and-typeroots
title: "types and typeRoots"
summary: "An `@types` package contributes ambient declarations — globals the whole program sees — and two options decide which ones load: `types` names exactly which packages to include, and `typeRoots` sets the folders they are found in. This lesson shows the change that landed in TypeScript 6 — `types` now defaults to `[]`, so ambient packages are opt-in rather than auto-included — then narrows a `types` list, relocates the search with `typeRoots`, and proves that `types` gates globals only, never the packages you `import`."
minutes: 27
objectives:
  - "Explain that `types` defaults to `[]` from TypeScript 6 on"
  - "Opt an ambient package in by naming it in `types`"
  - "Narrow the ambient surface by listing fewer packages"
  - "Point the compiler at a non-default folder with `typeRoots`"
  - "Explain that `types` affects globals, not imported packages"
sources:
  - title: "TypeScript tsconfig reference: types"
    url: https://www.typescriptlang.org/tsconfig/#types
  - title: "TypeScript tsconfig reference: typeRoots"
    url: https://www.typescriptlang.org/tsconfig/#typeRoots
  - title: "TypeScript Handbook: Consuming dependencies"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
resources:
  - title: "DefinitelyTyped README"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped#how-do-i-get-the-types
    kind: docs
    note: "How `@types/*` packages are published and found under `node_modules/@types`, the default root these options search. Typing a Node project with `@types/node` is the subject of [[typing-node]]."
  - title: "TypeScript tsconfig reference"
    url: https://www.typescriptlang.org/tsconfig
    kind: reference
    note: "The option list these two belong to, alongside `lib` and `include`. The guided tour of the whole file is [[tsconfig-in-depth]]."
---

## Who decides which globals exist

An `@types` package is ambient: its declarations are global, so installing `@types/node` makes `process` and `Buffer` exist everywhere, and `@types/jest` makes `describe` and `expect` exist everywhere, with no import. That is powerful and also a little dangerous — ambient declarations from a package you forgot you installed can quietly add names to your whole project. Two options govern it. `types` says **which** ambient packages to load; `typeRoots` says **where** to look for them.

For most of TypeScript's history the default was "load them all": every `@types` package the compiler could see was included automatically. From **TypeScript 6 onward that default changed** — `types` now defaults to `[]`, so nothing ambient is loaded unless you ask for it. A package can sit right there in `node_modules/@types` and go unseen:

```console runnable
$ mkdir -p ~/lab/ambient-and-global-types/roots

$ cd ~/lab/ambient-and-global-types/roots

$ mkdir -p node_modules/@types/sparkles node_modules/@types/banner

$ cat > node_modules/@types/sparkles/index.d.ts <<'EOF'
declare function sparkle(count: number): void
EOF

$ cat > node_modules/@types/banner/index.d.ts <<'EOF'
declare const BANNER: string
EOF

$ cat > app.ts <<'EOF'
sparkle(3)
console.log(BANNER)
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": { "noEmit": true },
  "files": ["app.ts"]
}
EOF

$ tsc
app.ts(1,1): error TS2304: Cannot find name 'sparkle'.
app.ts(2,13): error TS2304: Cannot find name 'BANNER'.
```

Both packages exist on disk, both declare real globals, and neither is loaded — `types` is `[]` by default, so the ambient surface starts empty. This is the opt-in model: you get exactly the globals you name, which makes a project's assumptions explicit and its builds faster.

```quiz
id: tt-default-empty
question: "From TypeScript 6 on, you have `@types/jest` in `node_modules/@types` but nothing in your `tsconfig.json` mentions it. Is `describe` a global?"
options:
  - text: "No — `types` defaults to `[]`, so an ambient package is not loaded until you name it (or let it default). You must opt it in."
    correct: true
  - "Yes — every `@types` package is always included automatically"
  - "Only if you also set `typeRoots`"
  - "Only in test files ending in `.test.ts`"
explain: "The automatic inclusion of all visible `@types` packages was the pre-6.0 behavior. From TypeScript 6, `types` defaults to `[]`, so ambient packages are opt-in: `@types/jest` adds `describe` only once you list it in `types`."
```

## types: name which packages

Set `types` to the list of ambient packages you actually want, and they load. Name both and the errors clear:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "noEmit": true,
    "types": ["sparkles", "banner"]
  },
  "files": ["app.ts"]
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

Because `types` is an explicit list, it also *narrows*. Drop `banner` and only `sparkle` survives — the global it did not list is gone again:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "noEmit": true,
    "types": ["sparkles"]
  },
  "files": ["app.ts"]
}
EOF

$ tsc
app.ts(2,13): error TS2304: Cannot find name 'BANNER'.
```

`sparkle` resolves, `BANNER` does not. This is the everyday use of `types`: a Node project sets `"types": ["node"]` to get `process` and friends without dragging in every other `@types` package a transitive dependency might have installed. You list what you depend on, and nothing else leaks in.

## typeRoots: where to look

By default the compiler searches for ambient packages in `node_modules/@types` — in the project and every enclosing folder. `typeRoots` replaces that search with folders you name. Put a hand-written declaration package in a `typings` folder and `types` alone cannot find it, because the default root does not include `typings`:

```console runnable
$ mkdir -p typings/house

$ cat > typings/house/index.d.ts <<'EOF'
declare const HOUSE_STYLE: string
EOF

$ cat > styled.ts <<'EOF'
console.log(HOUSE_STYLE)
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "noEmit": true,
    "types": ["house"]
  },
  "files": ["styled.ts"]
}
EOF

$ tsc
error TS2688: Cannot find type definition file for 'house'.
  The file is in the program because:
    Entry point of type library 'house' specified in compilerOptions
```

`TS2688` is the "I was told to load this ambient package but cannot find it" error — different from `TS2304`, which is "I have no declaration for this name." You named `house` in `types`, but the compiler only looked under `node_modules/@types`. Point `typeRoots` at `typings` and the same `types: ["house"]` resolves:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "noEmit": true,
    "typeRoots": ["./typings"],
    "types": ["house"]
  },
  "files": ["styled.ts"]
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

So the two options work as a pair: `typeRoots` sets the folders, `types` picks the packages inside them. Reach for `typeRoots` when your ambient declarations live somewhere other than `node_modules/@types` — a checked-in `typings` folder for shims you wrote by hand.

```quiz
id: tt-typeroots-vs-types
question: "What is the division of labor between `typeRoots` and `types`?"
options:
  - text: "`typeRoots` sets which folders ambient packages are searched in; `types` picks which packages within those folders to load"
    correct: true
  - "`typeRoots` lists packages and `types` lists folders"
  - "They are aliases; either one works alone"
  - "`typeRoots` controls imports and `types` controls globals"
explain: "`typeRoots` is about location — the default is `node_modules/@types`, and naming other folders replaces it. `types` is about selection — which packages, found in those roots, actually load. `TS2688` means the package was selected but not found in any root."
```

## types gates globals, not imports

One boundary matters. `types` governs the **ambient** surface — the globals a package adds. It does not touch the packages you reach by `import`. Even with `types` set to `[]`, an explicit import of a typed package resolves normally:

```console runnable
$ cat > consume.ts <<'EOF'
import { greet } from "greet"

console.log(greet("ada"))
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "noEmit": true,
    "types": []
  },
  "files": ["consume.ts"]
}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

The `greet` package ships its own `index.d.ts`, and the `import` finds it regardless of `types`, because module resolution is a separate mechanism from ambient inclusion. That is the mental model to keep: `types` is a filter on *globals*, not on your dependency graph. Setting `"types": ["node"]` does not stop you importing `lodash`; it only decides which packages get to add names to the global scope.

```mistakes
- **Expecting old auto-inclusion behavior.** Before TypeScript 6, every `@types` package loaded automatically; now `types` defaults to `[]`. If a global like `process` suddenly reads as `TS2304`, add `"types": ["node"]`.
- **Confusing `TS2688` with `TS2304`.** `TS2688` means a package you named in `types` was not found in any root — usually a `typeRoots` problem. `TS2304` means no declaration for a name exists at all.
- **Setting `typeRoots` and losing `node_modules/@types`.** `typeRoots` replaces the default search, it does not add to it. List `./node_modules/@types` alongside your custom folder if you still need the installed packages.
- **Thinking `types` blocks imports.** It only filters globals. An `import` of a typed package resolves whether or not the package is in `types`.
```

## Practice

```task
id: tt-opt-in
title: Opt an ambient package into the build
goal: |
  Work in `~/lab/ambient-and-global-types/roots-task`. An `@types/metrics` package is installed in `node_modules/@types`, declaring a global `record(name: string, value: number): void`, and `usage.ts` calls it. Because `types` defaults to `[]`, a plain config leaves `record` as `TS2304`. Write a `tsconfig.json` that names `metrics` in `types` (with `noEmit` on and `files` set to `["usage.ts"]`), so the build is clean.

  A clean build prints:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/roots-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/roots-task/node_modules/@types/metrics
  cat > /home/learner/lab/ambient-and-global-types/roots-task/node_modules/@types/metrics/index.d.ts <<'EOF'
  declare function record(name: string, value: number): void
  EOF
  cat > /home/learner/lab/ambient-and-global-types/roots-task/usage.ts <<'EOF'
  record("hits", 1)
  EOF
hints:
  - 'The ambient package is not loaded until you name it in `types`.'
  - 'Add `"types": ["metrics"]` to `compilerOptions`.'
  - 'Run `tsc` with no file arguments so it reads the config.'
checks:
  - name: The build type-checks with metrics opted in
    run: cd /home/learner/lab/ambient-and-global-types/roots-task && tsc && echo clean
    expect: clean
  - name: The config names metrics in types
    run: 'cd /home/learner/lab/ambient-and-global-types/roots-task && grep -q ''metrics'' tsconfig.json && echo found'
    expect: found
solution: |
  cd ~/lab/ambient-and-global-types/roots-task
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "noEmit": true,
      "types": ["metrics"]
    },
    "files": ["usage.ts"]
  }
  EOF
  tsc && echo clean
```

```task
id: tt-custom-root
title: Load a shim from a custom typeRoot
goal: |
  Still in `~/lab/ambient-and-global-types/roots-task`, a hand-written package `corp` lives in `./typings/corp`, declaring a global `CORP_ENV` (a `"staging" | "prod"` union), and `env-check.ts` reads it. Write a `check.json` config that both points `typeRoots` at `./typings` and names `corp` in `types`, so compiling `env-check.ts` succeeds.

  Compiling with the config prints:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/roots-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/roots-task/typings/corp
  cat > /home/learner/lab/ambient-and-global-types/roots-task/typings/corp/index.d.ts <<'EOF'
  declare const CORP_ENV: "staging" | "prod"
  EOF
  cat > /home/learner/lab/ambient-and-global-types/roots-task/env-check.ts <<'EOF'
  console.log(CORP_ENV)
  EOF
hints:
  - 'The package is under `./typings`, not `node_modules/@types`, so set `typeRoots` to `["./typings"]`.'
  - 'Still name the package in `types`: `"types": ["corp"]`.'
  - 'Compile the named config with `tsc -p check.json`.'
checks:
  - name: The custom root resolves the shim
    run: cd /home/learner/lab/ambient-and-global-types/roots-task && tsc -p check.json && echo clean
    expect: clean
  - name: The config sets a custom typeRoots
    run: 'cd /home/learner/lab/ambient-and-global-types/roots-task && grep -q ''typeRoots'' check.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/roots-task
  cat > check.json <<'EOF'
  {
    "compilerOptions": {
      "noEmit": true,
      "typeRoots": ["./typings"],
      "types": ["corp"]
    },
    "files": ["env-check.ts"]
  }
  EOF
  tsc -p check.json && echo clean
```
