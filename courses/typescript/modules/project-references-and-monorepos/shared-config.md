---
id: shared-config
title: "Shared config"
summary: "Every package in a monorepo wants the same strictness, module system, and declaration settings, and repeating them in each `tsconfig.json` means they drift apart. A base config plus `extends` fixes that: one `tsconfig.base.json` holds the shared `compilerOptions`, and each package extends it and adds only what is its own. This lesson builds a base and two packages that extend it, reads the merged result with `tsc --showConfig`, shows why path options like `outDir` must stay in each package rather than the base, and composes several bases with an `extends` array."
minutes: 24
objectives:
  - "Share compiler options across packages with a base config and `extends`"
  - "Inspect the merged, effective config with `tsc --showConfig`"
  - "Explain how `extends` resolves a relative path, and keep `outDir`/`rootDir` per package"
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
    note: "A path option that `extends` replaces rather than deep-merges, which is why each package names its own `include` instead of inheriting one. The reference for the glob rules it follows."
  - title: "TypeScript: tsc --showConfig"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
    kind: docs
    note: "The compiler flag that prints the fully resolved config — every inherited and implied option — without compiling. The way to see what `extends` actually produced."
---

## The same options, in every package

A monorepo's packages almost all want the same compiler settings: the same `strict`, the same `module`, `composite` on, declarations emitted. Copy those into every `tsconfig.json` and two things go wrong. The configs are verbose — the same ten lines in every package — and they **drift**: someone tightens `strict` in one package, forgets the others, and now the repo checks its code to two different standards.

The fix is `extends`. You write the shared options once in a base config, and each package's `tsconfig.json` inherits from it, adding only what is genuinely its own. Here is a base at the repo root holding the options every package shares — note it has **no** paths, only settings:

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

Each package extends it. The `extends` value is a path to the base; the package adds the one thing that is its own — where its source and output live:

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

The package's config is now three lines of its own plus everything the base gives it. Change `strict` once, in the base, and every package that extends it changes together.

## Seeing the merged result

`extends` merges invisibly — the package's config does not *show* `strict` or `composite`, it inherits them. To see what the compiler actually ends up with, ask it with `--showConfig`, which prints the fully resolved config and compiles nothing:

```console runnable
$ tsc --showConfig -p packages/core
```
```text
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

Everything is here: `composite`, `strict`, `declaration`, `declarationMap`, and `module` came from the base; `rootDir` and `outDir` from the package. The compiler also filled in what those imply — `moduleResolution` and `moduleDetection` follow from `module: nodenext`, `incremental` follows from `composite` — and resolved `include` to the concrete `files` it matched, and auto-excluded the `outDir`. `--showConfig` is the tool to reach for whenever you are unsure what a package's config really is after inheritance.

```quiz
id: sc-showconfig
question: "What does `tsc --showConfig -p packages/core` print?"
options:
  - text: "The fully resolved config — inherited options, implied options, and matched files — without compiling anything"
    correct: true
  - "Only the options written literally in that package's `tsconfig.json`"
  - "The compiled JavaScript output of the project"
  - "A list of type errors in the project"
explain: "`--showConfig` resolves `extends`, fills in implied options (like `moduleResolution` from `module`), expands `include` to the files it matched, and prints the result. It does not compile or type-check. It is the way to see what inheritance actually produced."
```

## Why paths stay in the package

There is a rule about `extends` that trips people up, and it is the reason the base above had no paths. A **relative path in a config is resolved relative to the file that wrote it** — so a path in the *base* is relative to the base's location, not to the package that extends it. Put `outDir` in the base and watch where it points. Give `core` a base that sets `outDir`:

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
```
```text
        "outDir": "../../dist",
```

The base lives two folders up, so its `"dist"` resolved to `../../dist` — a single `dist` at the **repo root**, shared by every package that extends the base. Build it and the output lands there, not in the package:

```console runnable
$ tsc -b packages/core

$ ls dist
```
```text
index.d.ts
index.js
```

`core`'s output went to `~/lab/project-references-and-monorepos/shared/dist`, the repo root, not `packages/core/dist`. That is almost never what you want — every package would fight over one output folder. So the rule in practice: **path options (`outDir`, `rootDir`, `include`, `files`) belong in each package; everything else goes in the base.** Restore the path-free base and put `outDir` back where it belongs:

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
```
```text
index.d.ts
index.d.ts.map
index.js
```

## Overriding and composing

A package can **override** an inherited option by setting it again — a looser package might turn one check off, a stricter leaf might add one. The package's value wins over the base's for that key, and everything else is still inherited.

And `extends` takes an **array**, not just one path, to compose several bases. Later entries win over earlier ones:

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
```
```text
        "noUncheckedIndexedAccess": true,
        "strict": true,
```

`app` now has `strict` from the first base and `noUncheckedIndexedAccess` from the second, merged. Composing bases this way lets a repo keep one "defaults" base and layer an extra "stricter" base onto the packages that want it, without repeating either.

```mistakes
- **Putting `outDir` or `rootDir` in the shared base.** A path in the base resolves relative to the base's folder, so a base-level `outDir: "dist"` points every package at one repo-root `dist`. Keep path options in each package; keep only settings in the base.
- **Trusting the package's config to tell you the whole story.** After `extends`, the file on disk is only the overrides. Run `tsc --showConfig` to see the real, merged config, including implied options.
- **Editing `strict` in one package instead of the base.** The point of the base is one place to change. Tighten the base and the whole repo moves together; tightening one package is the drift you were avoiding.
- **Expecting `extends` to merge `include`.** `include`, `files`, and `exclude` are replaced, not merged, by a child that sets them, and they are path options anyway — each package names its own. Only `compilerOptions` deep-merge.
```

## Practice

```task
id: sc-base-extends
title: Share a base across two packages
goal: |
  Work in `~/lab/project-references-and-monorepos/shared-task`. Write a root `tsconfig.base.json` whose `compilerOptions` set `composite: true`, `module: "nodenext"`, and `strict: true` — and no path options. Then write two packages, `packages/a` and `packages/b`, each with a `tsconfig.json` that `extends` the base and adds its own `rootDir: "src"`, `outDir: "dist"`, and `include: ["src"]`. Give each an `src/index.ts` exporting any value.

  Both packages must inherit `strict` and `composite` from the base. Prove it with `tsc --showConfig` and build each package.
setup: |
  mkdir -p /home/learner/lab/project-references-and-monorepos/shared-task/packages/a/src /home/learner/lab/project-references-and-monorepos/shared-task/packages/b/src
hints:
  - "The base has only `compilerOptions` (composite, module, strict) — no `rootDir`, `outDir`, or `include`."
  - "Each package's `extends` is `\"../../tsconfig.base.json\"`; it adds `rootDir`, `outDir`, and `include`."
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
