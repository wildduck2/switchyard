---
id: shared-config
title: "Shared config"
summary: "Every package in a monorepo wants the same strictness, module system and declaration settings, and repeating them in each `tsconfig.json` lets them drift apart. A base config and `extends` fix that. One `tsconfig.base.json` holds the shared `compilerOptions`, and each package extends it and adds only its own settings. This lesson builds a base and two packages that extend it, reads the merged result with `tsc --showConfig`, shows why path options like `outDir` must stay in each package instead of the base, and composes several bases with an `extends` array."
minutes: 24
objectives:
  - "Share compiler options across packages with a base config and `extends`"
  - "Inspect the merged config that takes effect with `tsc --showConfig`"
  - "Explain how `extends` resolves a relative path, and keep `outDir` and `rootDir` in each package"
  - "Override an inherited option in a single package"
  - "Compose several base configs with an `extends` array"
sources:
  - title: "TSConfig Reference: extends"
    url: https://www.typescriptlang.org/tsconfig/#extends
  - title: "TypeScript Handbook: What is a tsconfig.json"
    url: https://www.typescriptlang.org/docs/handbook/tsconfig-json.html
resources:
  - title: "TSConfig Reference: include"
    url: https://www.typescriptlang.org/tsconfig/#include
    kind: reference
    note: "A path option that a child config replaces instead of merging, which is why each package names its own `include` instead of inheriting one. It is the reference for the glob rules that it follows."
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
    kind: docs
    note: "The list of `tsc` flags, including `--showConfig`, which prints the fully resolved config, with every inherited and implied option, without compiling. It is the way to see what `extends` produced."
---

## The same options in every package

The packages of a monorepo almost all want the same compiler settings, the same `strict`, the same `module`, `composite` on and declarations emitted. Copy those into every `tsconfig.json`, and two things go wrong. The configs repeat the same lines in every package, and they drift. Someone tightens `strict` in one package, forgets the others, and now the repo checks its code to two different standards.

The fix is `extends`. You write the shared options once in a base config, and the `tsconfig.json` of each package inherits from it and adds only its own settings. The base below sits at the root of the repo and holds the options that every package shares. It has no paths, only settings.

```console runnable
$ mkdir -p ~/lab/project-references-and-monorepos/shared/packages/core/src ~/lab/project-references-and-monorepos/shared/packages/app/src

$ cd ~/lab/project-references-and-monorepos/shared

$ cat > tsconfig.base.json <<'EOF'
{
  "compilerOptions": {
    "composite": true,
    "module": "nodenext",
    "strict": true,
    "declaration": true,
    "declarationMap": true
  }
}
EOF
```

These commands print nothing. Each package extends the base. The `extends` value is a path to the base, and the package adds the one thing that is its own, where its source and output live.

```console runnable
$ cat > packages/core/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist"
  },
  "include": ["src"]
}
EOF

$ echo 'export const n: number = 1' > packages/core/src/index.ts
```

These commands print nothing too. The config of the package now holds three settings of its own, `rootDir`, `outDir` and `include`, plus everything that the base gives it. Change `strict` once, in the base, and every package that extends it changes together.

## Seeing the merged result

`extends` merges out of sight. The config of the package does not show `strict` or `composite`, because it inherits them. To see what the compiler ends up with, ask it with `--showConfig`, which prints the fully resolved config and compiles nothing.

```console runnable
$ tsc --showConfig -p packages/core
{
    "compilerOptions": {
        "composite": true,
        "declaration": true,
        "declarationMap": true,
        "module": "nodenext",
        "outDir": "./dist",
        "rootDir": "./src",
        "strict": true,
        "moduleResolution": "nodenext",
        "moduleDetection": "force",
        "incremental": true
    },
    "files": [
        "./src/index.ts"
    ],
    "include": [
        "src"
    ],
    "exclude": [
        "/home/learner/lab/project-references-and-monorepos/shared/packages/core/dist"
    ]
}
```

Everything is here. `composite`, `strict`, `declaration`, `declarationMap` and `module` came from the base, and `rootDir` and `outDir` came from the package, written as `./src` and `./dist`. The compiler also filled in what those settings imply. `moduleResolution` and `moduleDetection` follow from `module: nodenext`, and `incremental` follows from `composite`. It turned `include` into the concrete `files` that it matched, and it added the `outDir` to `exclude` as a full path, so that the output is never read as input. `--showConfig` is the tool to reach for whenever you are unsure what the config of a package is after inheritance.

```quiz
id: sc-showconfig
question: "What does `tsc --showConfig -p packages/core` print?"
options:
  - text: "The fully resolved config, with inherited options, implied options and matched files, because `--showConfig` resolves the config without compiling"
    correct: true
  - "Only the options written in that `tsconfig.json`, because inherited options stay hidden"
  - "The compiled JavaScript output, because `-p` builds the project"
  - "A list of type errors, because `--showConfig` checks the project"
explain: "`--showConfig` resolves `extends`, fills in implied options such as `moduleResolution` from `module`, expands `include` to the files that it matched and prints the result. It does not compile or type-check. It is the way to see what inheritance produced."
```

## Why paths stay in the package

One rule about `extends` trips people up, and it is the reason that the base above had no paths. A relative path in a config is resolved relative to the file that contains it. So a path in the base is relative to the folder of the base, not to the package that extends it. Put `outDir` in the base, and watch where it points.

```console runnable
$ cat > tsconfig.base.json <<'EOF'
{
  "compilerOptions": {
    "composite": true,
    "module": "nodenext",
    "strict": true,
    "declaration": true,
    "outDir": "dist"
  }
}
EOF

$ cat > packages/core/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": { "rootDir": "src" },
  "include": ["src"]
}
EOF

$ tsc --showConfig -p packages/core | grep outDir
        "outDir": "../../dist",
```

`grep outDir` keeps the one line of the output that names it. The base lives two folders up, so its `"dist"` resolved to `../../dist`, a single `dist` at the root of the repo, shared by every package that extends the base. Build it, and the output lands there, not in the package.

```console runnable
$ tsc -b packages/core

$ ls dist
index.d.ts
index.js
```

`tsc -b` prints nothing, and `ls dist` shows the JavaScript and the declaration of `core`. There is no `index.d.ts.map`, because this base leaves out `declarationMap`. The output of `core` went to `~/lab/project-references-and-monorepos/shared/dist`, the root of the repo, not `packages/core/dist`. That is almost never what you want, because every package would fight over one output folder. So the rule in practice is that path options, `outDir`, `rootDir`, `include` and `files`, belong in each package, and everything else goes in the base. Restore the base without paths, and put `outDir` back where it belongs.

```console runnable
$ cat > tsconfig.base.json <<'EOF'
{
  "compilerOptions": {
    "composite": true,
    "module": "nodenext",
    "strict": true,
    "declaration": true,
    "declarationMap": true
  }
}
EOF

$ cat > packages/core/tsconfig.json <<'EOF'
{
  "extends": "../../tsconfig.base.json",
  "compilerOptions": { "rootDir": "src", "outDir": "dist" },
  "include": ["src"]
}
EOF

$ rm -rf dist packages/core/dist packages/core/tsconfig.tsbuildinfo

$ tsc -b packages/core

$ ls packages/core/dist
index.d.ts
index.d.ts.map
index.js
```

`rm -rf` removes the stray `dist` at the root and the old output and cache of `core`, so that the next build starts clean. Now the output lands in `packages/core/dist`, and `index.d.ts.map` is back, because the restored base sets `declarationMap`.

## Overriding and composing

A package can override an inherited option by setting it again. A looser package might turn one check off, and a stricter leaf might add one. The value in the package wins over the value in the base for that key, and everything else is still inherited.

`extends` also takes an array, not only one path, to compose several bases. Later entries win over earlier ones.

```console runnable
$ cat > tsconfig.strict.json <<'EOF'
{ "compilerOptions": { "noUncheckedIndexedAccess": true } }
EOF

$ cat > packages/app/tsconfig.json <<'EOF'
{
  "extends": ["../../tsconfig.base.json", "../../tsconfig.strict.json"],
  "compilerOptions": { "rootDir": "src", "outDir": "dist" },
  "include": ["src"]
}
EOF

$ echo 'export const x = 1' > packages/app/src/index.ts

$ tsc --showConfig -p packages/app | grep -E 'strict|noUncheckedIndexedAccess'
        "noUncheckedIndexedAccess": true,
        "strict": true,
```

`grep -E` keeps the lines that match either name. `app` now has `strict` from the first base and `noUncheckedIndexedAccess` from the second, merged. Composing bases this way lets a repo keep one base of defaults and add a stricter base to the packages that want it, without repeating either.

```mistakes
- **Putting `outDir` or `rootDir` in the shared base.** A path in the base resolves relative to the folder of the base, so `outDir: "dist"` in the base points every package at one `dist` at the root of the repo. Keep path options in each package, and keep only settings in the base.
- **Trusting the config of the package to tell you everything.** After `extends`, the file on disk holds only the additions and overrides. Run `tsc --showConfig` to see the real, merged config, including implied options.
- **Editing `strict` in one package instead of the base.** The point of the base is one place to change. Tighten the base, and the whole repo moves together. Tightening one package is the drift that you were avoiding.
- **Expecting `extends` to merge `include`.** A child that sets `include`, `files` or `exclude` replaces the inherited value instead of merging with it, and they are path options anyway, so each package names its own. Only `compilerOptions` merge key by key.
```

## Practice

```task
id: sc-base-extends
title: Share a base across two packages
goal: |
  Work in `~/lab/project-references-and-monorepos/shared-task`. Write a root `tsconfig.base.json` whose `compilerOptions` set `composite: true`, `module: "nodenext"` and `strict: true`, with no path options. Then write two packages, `packages/a` and `packages/b`, each with a `tsconfig.json` that `extends` the base and adds its own `rootDir: "src"`, `outDir: "dist"` and `include: ["src"]`. Give each one an `src/index.ts` that exports any value. Both packages must inherit `strict` and `composite` from the base.

  One check reads the base, tests that it sets `strict` and `composite` and has no `outDir` or `rootDir`, and prints `true`. Another runs `tsc --showConfig -p packages/a` and counts the lines that set `strict` or `composite` to `true`, which must be `2`. The last tests that `packages/b` extends the base, builds both packages and tests that both `dist/index.js` files exist, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/shared-task/packages/a/src /home/learner/lab/project-references-and-monorepos/shared-task/packages/b/src
hints:
  - "The base has only `compilerOptions`, with `composite`, `module` and `strict`, and no `rootDir`, `outDir` or `include`."
  - "In each package, `extends` is `\"../../tsconfig.base.json\"`, and the package adds `rootDir`, `outDir` and `include`."
  - "Check the merged result with `tsc --showConfig -p packages/a`."
checks:
  - name: The base holds settings and no path options
    run: cd /home/learner/lab/project-references-and-monorepos/shared-task && node -e "const c=require('./tsconfig.base.json').compilerOptions; console.log(c.strict===true && c.composite===true && !('outDir' in c) && !('rootDir' in c))"
    expect: 'true'
  - name: Package a inherits strict and composite from the base
    run: 'cd /home/learner/lab/project-references-and-monorepos/shared-task && tsc --showConfig -p packages/a | grep -cE ''"strict": true|"composite": true'''
    expect: '2'
  - name: Both packages extend the base and build
    run: cd /home/learner/lab/project-references-and-monorepos/shared-task && grep -q 'tsconfig.base.json' packages/b/tsconfig.json && tsc -b packages/a packages/b && test -f packages/a/dist/index.js && test -f packages/b/dist/index.js && echo ok
    expect: ok
solution: |
  cd ~/lab/project-references-and-monorepos/shared-task
  cat > tsconfig.base.json <<'EOF'
  {
    "compilerOptions": {
      "composite": true,
      "module": "nodenext",
      "strict": true
    }
  }
  EOF
  cat > packages/a/tsconfig.json <<'EOF'
  {
    "extends": "../../tsconfig.base.json",
    "compilerOptions": { "rootDir": "src", "outDir": "dist" },
    "include": ["src"]
  }
  EOF
  echo 'export const a = 1' > packages/a/src/index.ts
  cat > packages/b/tsconfig.json <<'EOF'
  {
    "extends": "../../tsconfig.base.json",
    "compilerOptions": { "rootDir": "src", "outDir": "dist" },
    "include": ["src"]
  }
  EOF
  echo 'export const b = 2' > packages/b/src/index.ts
  tsc --showConfig -p packages/a
  tsc -b packages/a packages/b
```
