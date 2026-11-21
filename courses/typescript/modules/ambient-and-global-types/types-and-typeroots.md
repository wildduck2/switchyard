---
id: types-and-typeroots
title: "types and typeRoots"
summary: "An `@types` package adds ambient declarations, which are globals that the whole program sees. Two options decide which ones load. `types` names the packages to include, and `typeRoots` sets the folders where the compiler finds them. This lesson shows the change from TypeScript 6, where `types` defaults to `[]`, so you opt in to each ambient package instead of getting all of them. It then narrows a `types` list, moves the search with `typeRoots` and shows that `types` filters only globals, never the packages that you `import`."
minutes: 27
objectives:
  - "Explain that `types` defaults to `[]` from TypeScript 6 on"
  - "Opt in to an ambient package by naming it in `types`"
  - "Narrow the set of globals by listing fewer packages"
  - "Point the compiler at another folder with `typeRoots`"
  - "Explain that `types` affects globals, not imported packages"
sources:
  - title: "TSConfig Reference: types"
    url: https://www.typescriptlang.org/tsconfig/#types
  - title: "TSConfig Reference: typeRoots"
    url: https://www.typescriptlang.org/tsconfig/#typeRoots
  - title: "TypeScript Modules Guide: Choosing Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
resources:
  - title: "GitHub: DefinitelyTyped README"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped#what-are-declaration-files-and-how-do-i-get-them
    kind: docs
    note: "How `@types` packages are published and installed under `node_modules/@types`, the default folder that these options search. [[typing-node]] covers typing a Node project with `@types/node`."
  - title: "TSConfig Reference"
    url: https://www.typescriptlang.org/tsconfig
    kind: reference
    note: "The list of options that these two belong to, along with `lib` and `include`. [[tsconfig-in-depth]] tours the whole file."
---

## Who decides which globals exist

An `@types` package is ambient, which means that its declarations are global. Installing `@types/node` makes `process` and `Buffer` exist everywhere, and `@types/jest` makes `describe` and `expect` exist everywhere, with no import. That is useful and also a little risky, because a package that you forgot about can add names to your whole project without a sign. Two options control it. `types` says which ambient packages to load, and `typeRoots` says where to look for them.

For most of the history of TypeScript, the compiler loaded every `@types` package that it could see. TypeScript 6 changed that default. `types` now defaults to `[]`, so the compiler loads no ambient package unless you ask for it. A package can sit in `node_modules/@types` and go unseen:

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

Both packages exist on disk and both declare globals, but neither is loaded, because `types` is `[]` by default. So `sparkle` at `(1,1)` and `BANNER` at `(2,13)` have no declaration. You get exactly the globals that you name, which makes the assumptions of a project explicit and its builds faster.

```quiz
id: tt-default-empty
question: "From TypeScript 6 on, you have `@types/jest` in `node_modules/@types` but nothing in your `tsconfig.json` mentions it. Is `describe` a global?"
options:
  - text: "No, because `types` defaults to `[]`, so an ambient package is not loaded until you name it"
    correct: true
  - "Yes, because the compiler includes every `@types` package that it can see"
  - "Only if you also set `typeRoots`, because `typeRoots` turns the package on"
  - "Only in files ending in `.test.ts`, because test globals apply only to tests"
explain: "Loading every visible `@types` package was the behavior before TypeScript 6. Since TypeScript 6, `types` defaults to `[]`, so you opt in to each ambient package. `@types/jest` adds `describe` only once you list `jest` in `types`."
```

## types: name which packages

Set `types` to the list of ambient packages that you want, and they load. Name both, and the errors clear:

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

Because `types` is an explicit list, it also narrows. Drop `banner`, and only `sparkle` remains. The global that the list leaves out is gone again:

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

`sparkle` resolves, and `BANNER` at `(2,13)` does not. This is the everyday use of `types`. A Node project sets `"types": ["node"]` to get `process` and the other Node globals without every other `@types` package that a dependency might have installed. You list what you depend on, and nothing else gets in.

## typeRoots: where to look

By default, the compiler searches for ambient packages in `node_modules/@types`, in the project folder and in every folder above it. `typeRoots` replaces that search with folders that you name. Put a hand-written declaration package in a `typings` folder, and `types` alone cannot find it, because the default search does not include `typings`:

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

`TS2688` is the error for an ambient package that the compiler was told to load but cannot find. It differs from `TS2304`, which means that a name has no declaration. It has no file position, because the request came from the config, and the indented lines say why the compiler looked for `house`. You named `house` in `types`, but the compiler looked only under `node_modules/@types`. Point `typeRoots` at `typings`, and the same `types: ["house"]` resolves:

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

So the two options work as a pair. `typeRoots` sets the folders, and `types` picks the packages inside them. Reach for `typeRoots` when your ambient declarations live somewhere other than `node_modules/@types`, such as a `typings` folder in the repository for declarations that you wrote by hand.

```quiz
id: tt-typeroots-vs-types
question: "What is the division of labor between `typeRoots` and `types`?"
options:
  - text: "`typeRoots` sets the folders to search for ambient packages, and `types` picks the packages in those folders to load"
    correct: true
  - "`typeRoots` lists packages and `types` lists folders, because the names are the other way round"
  - "Either one works alone, because they are two names for one option"
  - "`typeRoots` controls imports and `types` controls globals, because roots apply to modules"
explain: "`typeRoots` is about location. The default is `node_modules/@types`, and naming other folders replaces it. `types` is about selection, which means the packages in those folders that load. `TS2688` means that a package was selected but was not found in any of the folders."
```

## types gates globals, not imports

One limit matters. `types` controls only the globals that ambient packages add. It does not touch the packages that you reach by `import`. Make a small `greet` package that ships its own declaration file:

```console runnable
$ mkdir -p node_modules/greet

$ cat > node_modules/greet/package.json <<'EOF'
{ "name": "greet", "version": "1.0.0", "types": "index.d.ts" }
EOF

$ cat > node_modules/greet/index.d.ts <<'EOF'
export declare function greet(name: string): string
EOF
```

Even with `types` set to `[]`, an import of the typed package resolves as usual:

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

The `import` finds `node_modules/greet/index.d.ts` whatever `types` says, because module resolution is separate from loading ambient packages. Keep that model. `types` filters globals, not your dependencies. Setting `"types": ["node"]` does not stop you from importing `lodash`. It decides only which packages can add names to the global scope.

One case looks like an exception. `@types/node` declares the built-in modules of Node, such as `node:fs`, inside ambient `declare module` blocks instead of as files that an import can find. So `import { readFile } from "node:fs"` resolves only when `node` is in `types`, and with `"types": []` it fails with `TS2591`. [[typing-node]] covers that setup.

```mistakes
- **Expecting the old automatic loading.** Before TypeScript 6, every `@types` package loaded on its own. Now `types` defaults to `[]`. If a global such as `process` suddenly fails with `TS2304`, add `"types": ["node"]`.
- **Confusing `TS2688` with `TS2304`.** `TS2688` means that a package you named in `types` was not found in any folder, which is usually a `typeRoots` problem. `TS2304` means that a name has no declaration at all.
- **Setting `typeRoots` and losing `node_modules/@types`.** `typeRoots` replaces the default search instead of adding to it. List `./node_modules/@types` next to your own folder if you still need the installed packages.
- **Thinking that `types` blocks imports.** It filters only globals. An `import` of a typed package resolves whether or not the package is in `types`.
```

## Practice

```task
id: tt-opt-in
title: Opt an ambient package into the build
goal: |
  Work in `~/lab/ambient-and-global-types/roots-task`. The setup installs an `@types/metrics` package in `node_modules/@types` that declares a global `record(name: string, value: number): void`, and writes a `usage.ts` that calls it. Because `types` defaults to `[]`, a plain config leaves `record` as `TS2304`. Write a `tsconfig.json` that names `metrics` in `types`, with `noEmit` on and `files` set to `["usage.ts"]`.

  One check runs `tsc` with no arguments, which must report no errors. Another looks for `metrics` in `tsconfig.json`.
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
  - 'Run `tsc` with no file arguments so that it reads the config.'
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
  Work in `~/lab/ambient-and-global-types/roots-task`. The setup writes a hand-written package `corp` in `./typings/corp` that declares a global `CORP_ENV`, a `"staging" | "prod"` union, and an `env-check.ts` that reads it. Write a `check.json` config that points `typeRoots` at `./typings`, names `corp` in `types` and sets `files` to `["env-check.ts"]`.

  One check runs `tsc -p check.json`, which must report no errors. Another looks for `typeRoots` in `check.json`.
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
  - 'Name the package in `types` too, as in `"types": ["corp"]`.'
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
