---
id: paths-vs-real-resolution
title: "paths versus real resolution"
summary: "The `paths` option lets you import `@lib/thing` instead of `../../../lib/thing`, and the first time you try it everything type-checks — which is exactly the trap, because `paths` remaps names only inside the compiler and the runtime has never heard of your alias. This lesson watches `tsc` resolve a `paths` alias cleanly, watches plain Node reject the very same import at runtime, then watches a loader that reads `paths` make it work — and meets the `TS5102` that tells you `baseUrl` is gone and how to replace it."
minutes: 27
objectives:
  - "Configure a `paths` alias and see `tsc` type-check an import through it"
  - "Explain that `paths` is a compile-time remap the runtime does not perform"
  - "See plain Node reject an aliased import that the compiler accepted"
  - "See a loader that reads `paths` (tsx) resolve the same import"
  - "Recognize `TS5102` for the removed `baseUrl` and use the `paths` replacement"
sources:
  - title: "TypeScript: paths"
    url: https://www.typescriptlang.org/tsconfig/#paths
  - title: "TypeScript Handbook: Modules reference — paths"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#paths
  - title: "TypeScript 7.0: baseUrl removal"
    url: https://www.typescriptlang.org/tsconfig/#baseUrl
resources:
  - title: "tsx: how it resolves modules"
    url: https://tsx.is/
    kind: reference
    note: "The loader used here to make a `paths` alias resolve at runtime. Explains that tsx reads your tsconfig, which is why the aliased import runs under it but not under plain node."
  - title: "TypeScript Handbook: Modules reference — the resolution algorithm"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#module-resolution
    kind: docs
    note: "The full account of where `paths` sits in resolution and why it is a compiler-only step. Background for why a bundler or loader must repeat it."
---

## paths maps a name to a file — in the compiler

A deep import like `import { parse } from "../../../core/lib/parse.js"` is ugly and brittle; move the file and every `../` count is wrong. The `paths` option lets you give such a location a short alias and import that instead:

```console runnable
$ mkdir -p ~/lab/module-resolution/paths

$ cd ~/lab/module-resolution/paths

$ cat > package.json <<'EOF'
{ "name": "paths-demo", "type": "module" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "paths": {
      "@lib": ["./lib.ts"]
    },
    "noEmit": true
  }
}
EOF

$ cat > lib.ts <<'EOF'
export const hi = "hi from lib"
EOF

$ cat > main.ts <<'EOF'
import { hi } from "@lib"
console.log(hi)
EOF

$ tsc

$ echo "exit $?"
exit 0
```

It type-checks. `tsc` saw `@lib`, looked it up in the `paths` table, found `./lib.ts`, and checked `main.ts` against that file. The import reads clean and the types flow. Everything looks finished — and that is precisely where people get hurt, because nothing you just did changed what happens when the code actually runs.

## The runtime has never heard of @lib

`paths` is a **compiler-only** remap. It tells `tsc` how to find a file for type-checking, and it does not survive into the output: TypeScript does not rewrite `"@lib"` into a real path on emit. So when a plain runtime loads the program, it sees the literal string `@lib` and tries to resolve it as an ordinary package — and fails:

```console
$ node main.ts
...
TypeError [ERR_INVALID_MODULE_SPECIFIER]: Invalid module "@lib" is not a valid package name imported from .../paths/main.ts
    ...
  code: 'ERR_INVALID_MODULE_SPECIFIER'
}
```

Node runs the `.ts` file by stripping its types, reaches the `import "@lib"`, and treats `@lib` the only way it knows — as a package name to find in `node_modules`. There is no such package, so it throws `ERR_INVALID_MODULE_SPECIFIER`. The compiler was perfectly happy; the runtime is lost. This is the whole hazard of `paths`: a green type-check tells you nothing about whether the program resolves at runtime.

```quiz
id: pr-compile-only
question: "`tsc` type-checks an import of a `paths` alias with no error, but `node` throws `ERR_INVALID_MODULE_SPECIFIER` on it. Why?"
options:
  - text: "`paths` remaps the name only inside the compiler; it is not rewritten on emit, so the runtime sees the raw alias"
    correct: true
  - "The alias was spelled wrong in one of the two tools"
  - "`node` cannot run TypeScript files at all"
  - "`tsc` silently created the missing module"
explain: "`paths` is a compile-time-only mapping. TypeScript does not rewrite the specifier when it emits, so a plain runtime receives the literal alias and cannot resolve it. Something else has to perform the same remap at runtime."
```

## A loader or bundler closes the gap

For a `paths` alias to work at runtime, the thing that loads your code has to perform the same remap. A bundler (Vite, webpack, esbuild) does it through its own alias config; a TypeScript-aware loader like `tsx` does it by reading your `tsconfig.json` directly. Run the identical program under `tsx` and the alias resolves:

```console runnable
$ cd ~/lab/module-resolution/paths

$ tsx main.ts
hi from lib
```

Same files, same `@lib` import — but `tsx` read the `paths` table from `tsconfig.json`, mapped `@lib` to `./lib.ts`, and the program printed `hi from lib`. That is the rule to carry out of this lesson: **`paths` needs a bundler or a runtime loader that honors it.** Use it freely in a project that is bundled or run through such a loader; do not use it in code meant to run under plain Node with no build step, because there the alias has nothing to resolve it. The [[building-and-bundling]] module shows the bundler side of that remap.

## baseUrl is gone

If you learned `paths` a few years ago, you learned it alongside `baseUrl` — you set `baseUrl` to a root and `paths` was resolved relative to it, and `baseUrl` alone let you write bare imports like `import x from "components/x"`. TypeScript 7 removed `baseUrl`. Setting it is now an error:

```console runnable
$ mkdir -p ~/lab/module-resolution/baseurl

$ cd ~/lab/module-resolution/baseurl

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "baseUrl": ".",
    "noEmit": true
  }
}
EOF

$ tsc
tsconfig.json(5,5): error TS5102: Option 'baseUrl' has been removed. Please remove it from your configuration.
  Use '"paths": {"*": ["./*"]}' instead.
```

The error carries its own migration. Two things changed. First, `paths` entries no longer need `baseUrl` — they are resolved relative to the `tsconfig.json` that declares them, which is why the `"@lib": ["./lib.ts"]` above worked with no `baseUrl` in sight. Second, the old `baseUrl`-only trick of bare imports is replaced by an explicit wildcard mapping: `"paths": { "*": ["./*"] }` says "resolve any bare specifier against this directory," doing on purpose what `baseUrl` used to do as a side effect. Writing it out keeps the intent visible instead of hiding it in a root setting.

```mistakes
- **Shipping `paths` to plain Node with no build step.** The compiler accepts the alias, the runtime throws `ERR_INVALID_MODULE_SPECIFIER`. `paths` needs a bundler or a loader like tsx.
- **Trusting a green `tsc` to mean the import resolves at runtime.** `paths` is compile-time only; type-checking success says nothing about runtime resolution.
- **Setting `baseUrl`.** It is removed in TypeScript 7 (`TS5102`). `paths` now resolves relative to `tsconfig.json`; use `"paths": {"*": ["./*"]}` for the old bare-import behavior.
- **Expecting TypeScript to rewrite the alias on emit.** It does not. The emitted import keeps the literal specifier, which is the whole reason the runtime needs its own mapping.
```

## Practice

```task
id: pr-paths-alias
title: Resolve an alias through a loader
goal: |
  Work in `~/lab/module-resolution/alias`. Make an ESM project (`package.json` with `"type": "module"`). Create `data.ts` exporting `const value = "aliased!"`, and give `tsconfig.json` a `paths` entry `"@data": ["./data.ts"]` (with `nodenext` module and resolution, `noEmit`). Write `main.ts` that imports `@data` and prints `value`.

  It must type-check, and running it under `tsx` must print:

  ```
  aliased!
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/alias
hints:
  - 'No `baseUrl` — `paths` resolves relative to the `tsconfig.json`.'
  - 'The import is the bare alias: `import { value } from "@data"`.'
  - 'Run it with `tsx main.ts`, which reads the `paths` table; plain node would not.'
checks:
  - name: The alias type-checks
    run: 'cd /home/learner/lab/module-resolution/alias && tsc && echo clean'
    expect: clean
  - name: A loader that honors paths resolves it
    run: cd /home/learner/lab/module-resolution/alias && tsx main.ts
    expect: 'aliased!'
solution: |
  cd ~/lab/module-resolution/alias
  cat > package.json <<'EOF'
  { "name": "alias", "type": "module" }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "paths": { "@data": ["./data.ts"] },
      "noEmit": true
    }
  }
  EOF
  cat > data.ts <<'EOF'
  export const value = "aliased!"
  EOF
  cat > main.ts <<'EOF'
  import { value } from "@data"
  console.log(value)
  EOF
  tsc && tsx main.ts
```

```task
id: pr-baseurl-gone
title: Meet the removed baseUrl
goal: |
  Still in `~/lab/module-resolution/alias`, add `"baseUrl": "."` to the `compilerOptions` and confirm `tsc` reports `TS5102` — `baseUrl` has been removed. Then take it back out and confirm `tsc` is clean, proving `paths` needs no `baseUrl`.
setup: |
  mkdir -p /home/learner/lab/module-resolution/alias
hints:
  - 'The error is `TS5102`, reported against the `tsconfig.json`.'
  - 'The message suggests `"paths": {"*": ["./*"]}` for the old bare-import behavior.'
  - 'Removing `baseUrl` leaves the `paths` alias working on its own.'
checks:
  - name: Setting baseUrl raises TS5102
    run: |
      cd /home/learner/lab/module-resolution/alias
      cat > tsconfig.json <<'EOF'
      {
        "compilerOptions": {
          "module": "nodenext",
          "moduleResolution": "nodenext",
          "baseUrl": ".",
          "paths": { "@data": ["./data.ts"] },
          "noEmit": true
        }
      }
      EOF
      tsc 2>&1 | grep -q TS5102 && echo ok
    expect: ok
  - name: Without baseUrl the paths alias still type-checks
    run: |
      cd /home/learner/lab/module-resolution/alias
      cat > tsconfig.json <<'EOF'
      {
        "compilerOptions": {
          "module": "nodenext",
          "moduleResolution": "nodenext",
          "paths": { "@data": ["./data.ts"] },
          "noEmit": true
        }
      }
      EOF
      tsc && echo clean
    expect: clean
solution: |
  cd ~/lab/module-resolution/alias
  # add baseUrl -> TS5102
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "baseUrl": ".",
      "paths": { "@data": ["./data.ts"] },
      "noEmit": true
    }
  }
  EOF
  tsc || true
  # remove it -> clean
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "paths": { "@data": ["./data.ts"] },
      "noEmit": true
    }
  }
  EOF
  tsc && echo clean
```
