---
id: paths-vs-real-resolution
title: "paths versus real resolution"
summary: "The `paths` option lets you import `@lib/thing` instead of `../../../lib/thing`, and the first time you try it, everything type-checks. That is the trap, because `paths` remaps names only inside the compiler, and the runtime has never heard of your alias. This lesson watches `tsc` resolve a `paths` alias cleanly, watches plain Node reject the same import at runtime and then watches a loader that reads `paths` make it work. It also meets the `TS5102` that says `baseUrl` is gone, and shows how to replace it."
minutes: 27
objectives:
  - "Configure a `paths` alias and see `tsc` type-check an import through it"
  - "Explain that `paths` is a compile-time remap that the runtime does not perform"
  - "See plain Node reject an aliased import that the compiler accepted"
  - "See a loader that reads `paths`, such as tsx, resolve the same import"
  - "Recognize `TS5102` for the removed `baseUrl` and use the `paths` replacement"
sources:
  - title: "TSConfig Reference: paths"
    url: https://www.typescriptlang.org/tsconfig/#paths
  - title: "TypeScript Handbook: paths"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#paths
  - title: "TSConfig Reference: baseUrl"
    url: https://www.typescriptlang.org/tsconfig/#baseUrl
resources:
  - title: "tsx: TypeScript Execute"
    url: https://tsx.is/
    kind: reference
    note: "The loader that this lesson uses to make a `paths` alias resolve at runtime. tsx reads your tsconfig, which is why the aliased import runs under it but not under plain Node."
  - title: "TypeScript Handbook: Module resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#module-resolution
    kind: docs
    note: "The full account of where `paths` sits in resolution and why only the compiler performs it. It explains why a bundler or loader must repeat the step."
---

## paths maps a name to a file, in the compiler

A deep import like `import { parse } from "../../../core/lib/parse.js"` is ugly and brittle. Move the file, and every count of `../` is wrong. The `paths` option lets you give such a location a short alias and import that instead:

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

The commands before `tsc` print nothing. `tsc` prints nothing too, and `echo` prints `exit 0`. `tsc` saw `@lib`, looked it up in the `paths` table, found `./lib.ts` and checked `main.ts` against that file. The import reads clean, and the types flow. Everything looks finished, and that is where people get hurt, because nothing that you did changed what happens when the code runs.

## The runtime has never heard of @lib

`paths` is a remap that only the compiler performs. It tells `tsc` how to find a file for type-checking, and it does not survive into the output, because TypeScript does not rewrite `"@lib"` into a real path on emit. So when a plain runtime loads the program, it sees the literal string `@lib`, tries to resolve it as an ordinary package and fails. In the lab, Node 24 prints:

```console
$ node main.ts
node:internal/modules/package_json_reader:287
    throw new ERR_INVALID_MODULE_SPECIFIER(
          ^

TypeError [ERR_INVALID_MODULE_SPECIFIER]: Invalid module "@lib" is not a valid package name imported from /home/learner/lab/module-resolution/paths/main.ts
    at parsePackageName (node:internal/modules/package_json_reader:287:11)
    at Object.getPackageJSONURL (node:internal/modules/package_json_reader:298:53)
    at packageResolve (node:internal/modules/esm/resolve:784:25)
    at moduleResolve (node:internal/modules/esm/resolve:873:18)
    at defaultResolve (node:internal/modules/esm/resolve:1006:11)
    at #cachedDefaultResolve (node:internal/modules/esm/loader:705:20)
    at #resolveAndMaybeBlockOnLoaderThread (node:internal/modules/esm/loader:725:38)
    at ModuleLoader.resolveSync (node:internal/modules/esm/loader:763:56)
    at #resolve (node:internal/modules/esm/loader:687:17)
    at ModuleLoader.getOrCreateModuleJob (node:internal/modules/esm/loader:607:35) {
  code: 'ERR_INVALID_MODULE_SPECIFIER'
}

Node.js v24.22.2
```

Node runs the `.ts` file by stripping its types, reaches the import of `@lib` and treats `@lib` the only way that it can, as a package name. A scoped package name needs a slash, as in `@scope/name`, so `@lib` is not even a valid name, and Node throws before it looks in `node_modules`. Reading the output from the top:

- The first three lines point at the line inside Node that threw the error.
- The `TypeError` line is the message, with the error code and the file that holds the import.
- The `at` lines are the stack through the Node ESM resolver. `parsePackageName`, `packageResolve` and `moduleResolve` show that it handled `@lib` as a package name.
- The `code` property repeats the error code for programs that catch the error, and the last line names the Node version.

An alias without the `@`, such as `lib`, passes the name check and fails with `ERR_MODULE_NOT_FOUND` instead, because no package by that name is installed. Either way, the compiler was happy, and the runtime is lost. This is the hazard of `paths`. A clean type-check tells you nothing about whether the program resolves at runtime.

```quiz
id: pr-compile-only
question: "`tsc` type-checks an import of a `paths` alias with no error, but `node` throws `ERR_INVALID_MODULE_SPECIFIER` on it. Why?"
options:
  - text: "A compile-time remap, because `paths` is not rewritten on emit, so the runtime sees the raw alias"
    correct: true
  - "A spelling mistake, because the alias was spelled differently for the two tools"
  - "A missing feature, because `node` cannot run TypeScript files at all"
  - "A generated module, because `tsc` created the missing module for itself"
explain: "`paths` is a mapping that only the compiler performs. TypeScript does not rewrite the specifier when it emits, so a plain runtime receives the literal alias and cannot resolve it. Something else has to perform the same remap at runtime."
```

## A loader or bundler closes the gap

For a `paths` alias to work at runtime, the tool that loads your code has to perform the same remap. A bundler, such as Vite, webpack or esbuild, does it through its alias settings, and some bundlers, esbuild among them, read `paths` from `tsconfig.json`. A loader that understands TypeScript, such as `tsx`, does it by reading your `tsconfig.json`. Run the same program under `tsx`, and the alias resolves:

```console runnable
$ cd ~/lab/module-resolution/paths

$ tsx main.ts
hi from lib
```

The `cd` command prints nothing, and `tsx` prints `hi from lib`. The files and the `@lib` import are the same, but `tsx` read the `paths` table from `tsconfig.json` and mapped `@lib` to `./lib.ts`. That gives the rule to take from this lesson, which is that `paths` needs a bundler or a runtime loader that honors it. Use it freely in a project that is bundled or run through such a loader. Do not use it in code that runs under plain Node with no build step, because there nothing resolves the alias. For that code, the `imports` field of `package.json` defines aliases that start with `#`, which Node understands at runtime and which TypeScript also resolves under the Node modes. [[building-and-bundling]] covers the bundler side of the remap.

## baseUrl is gone

If you learned `paths` a few years ago, you learned it alongside `baseUrl`. You set `baseUrl` to a root, and `paths` was resolved relative to it. `baseUrl` alone also let you write bare imports like `import x from "components/x"`. TypeScript 7 removed `baseUrl`, and setting it is now an error:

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

$ cat > main.ts <<'EOF'
export const x = 1
EOF

$ tsc
tsconfig.json(5,5): error TS5102: Option 'baseUrl' has been removed. Please remove it from your configuration.
  Use '"paths": {"*": ["./*"]}' instead.
```

The commands before `tsc` print nothing. The folder gets a `main.ts` so that the compiler has an input. Without one, TypeScript 7 also reports `TS18003`, which says that no inputs were found. The position `(5,5)` is the `"baseUrl"` key on line 5, and the indented second line is the migration that the error suggests.

Two things changed. First, `paths` entries no longer need `baseUrl`. They are resolved relative to the `tsconfig.json` that declares them, which is why `"@lib": ["./lib.ts"]` worked above with no `baseUrl`. Second, the bare imports that `baseUrl` allowed are replaced by an explicit wildcard mapping. `"paths": { "*": ["./*"] }` resolves any bare specifier against this folder, which does on purpose what `baseUrl` used to do as a side effect. Under the Node modes, such an import still needs its extension, as in `components/x.js`. Without it, the compiler cannot find the module and reports `TS2307`. Writing the mapping out keeps the intent visible instead of hiding it in a root setting.

```mistakes
- **Shipping `paths` to plain Node with no build step.** The compiler accepts the alias, and the runtime throws an error such as `ERR_INVALID_MODULE_SPECIFIER`. `paths` needs a bundler or a loader like tsx.
- **Trusting a clean `tsc` to mean that the import resolves at runtime.** `paths` works only at compile time, so a successful type-check says nothing about runtime resolution.
- **Setting `baseUrl`.** It is removed in TypeScript 7 and raises `TS5102`. `paths` now resolves relative to `tsconfig.json`, and `"paths": {"*": ["./*"]}` gives the old bare-import behavior.
- **Expecting TypeScript to rewrite the alias on emit.** It does not. The emitted import keeps the literal specifier, which is why the runtime needs its own mapping.
```

## Practice

```task
id: pr-paths-alias
title: Resolve an alias through a loader
goal: |
  Work in `~/lab/module-resolution/alias`. Make an ESM project, with a `package.json` that has `"type": "module"`. Create a `data.ts` that exports `const value = "aliased!"`. Give `tsconfig.json` a `paths` entry, `"@data": ["./data.ts"]`, along with `nodenext` for `module` and `moduleResolution`, and `noEmit`. Write a `main.ts` that imports `@data` and prints `value`.

  One check runs `tsc && echo clean`, which must print `clean`. Another runs `tsx main.ts`, which must print exactly:

  ```
  aliased!
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/alias
hints:
  - 'You need no `baseUrl`, because `paths` resolves relative to the `tsconfig.json`.'
  - 'The import uses the bare alias, as in `import { value } from "@data"`.'
  - 'Run it with `tsx main.ts`, which reads the `paths` table, where plain `node` would not.'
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
  Work in `~/lab/module-resolution/alias`, which still holds the project from the last task. Add `"baseUrl": "."` to the `compilerOptions`, and confirm that `tsc` reports `TS5102`, because `baseUrl` has been removed. Then take it back out, and confirm that `tsc` is clean, which proves that `paths` needs no `baseUrl`.

  One check writes the config with `baseUrl` and looks for `TS5102` in the output of `tsc`. Another writes it without `baseUrl` and runs `tsc && echo clean`, which must print exactly:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/alias
hints:
  - 'The error is `TS5102`, and it points at the `tsconfig.json`.'
  - 'The message suggests `"paths": {"*": ["./*"]}` for the old behavior of bare imports.'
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
