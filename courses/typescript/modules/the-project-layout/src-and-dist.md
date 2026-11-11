---
id: src-and-dist
title: "src and dist"
summary: "You write TypeScript in `src`, and you publish compiled JavaScript from `dist` — never the other way around. This split is the backbone of a package: `rootDir` and `outDir` tell the compiler to mirror `src` into `dist` as `.js` plus `.d.ts`, the `files` field (or an `.npmignore`) decides which of those folders reaches the registry, and the entry-point fields point at `dist`, not `src`. This lesson runs a real build, reads the emitted `.js` and `.d.ts`, and uses `npm pack` to prove that only `dist` ships."
minutes: 25
objectives:
  - "Separate TypeScript source in `src` from compiled output in `dist`"
  - "Mirror `src` into `dist` with `rootDir` and `outDir`"
  - "Emit `.js` and `.d.ts` together and read what the compiler produced"
  - "Control the published tarball with the `files` field"
  - "Point the entry-point fields at `dist`, never `src`"
sources:
  - title: "TSConfig reference: outDir"
    url: https://www.typescriptlang.org/tsconfig/#outDir
  - title: "TSConfig reference: rootDir"
    url: https://www.typescriptlang.org/tsconfig/#rootDir
  - title: "npm docs: package.json files"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#files
resources:
  - title: "npm docs: npm-pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
    kind: docs
    note: "The command this lesson uses to preview the published tarball — `--dry-run` lists exactly what would be included without creating or uploading anything, the surest way to check `files` before you publish."
  - title: "TSConfig reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "The flag that emits a `.d.ts` beside each `.js`, so a published `dist` carries both the runtime code and the types consumers resolve through the `types` field."
---

## Source in, build out

A TypeScript package has two kinds of file that must never be confused: the `.ts` **source** you edit, and the `.js` plus `.d.ts` **build output** a consumer runs and type-checks against. The convention that keeps them apart is two folders — `src` for everything you write, `dist` for everything the compiler produces. You edit `src`; you publish `dist`; the compiler is the one-way bridge between them.

The reason it is one-way: consumers should never receive your `.ts` files. Shipping source would force every consumer to compile it with your exact settings, and it would leak your implementation. Instead you compile once, and ship the result.

## Mirroring src into dist

Two compiler options wire the folders together. `rootDir` names where the source lives, and `outDir` names where the output goes; the compiler mirrors the structure of one into the other. A `tsconfig.json` that builds `src` into `dist`, emitting declarations:

```console runnable
$ mkdir -p ~/lab/the-project-layout/build-demo/src

$ cd ~/lab/the-project-layout/build-demo

$ cat > src/index.ts <<'EOF'
export function slugify(title: string): string {
  return title.toLowerCase().replace(/\s+/g, "-")
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "declaration": true,
    "module": "nodenext"
  },
  "include": ["src"]
}
EOF

$ cat > package.json <<'EOF'
{
  "name": "slugkit",
  "version": "1.0.0",
  "type": "module",
  "main": "dist/index.js",
  "types": "dist/index.d.ts",
  "files": ["dist"]
}
EOF
```

Now run the build. `tsc -p .` compiles the project described by `tsconfig.json`, with no file arguments, so it honours every option in the config:

```console runnable
$ tsc -p .

$ ls dist
index.d.ts
index.js
```

The compiler mirrored `src/index.ts` into two files under `dist`: `index.js` (the runtime code) and `index.d.ts` (the declaration, because `"declaration": true`). Read them:

```console runnable
$ cat dist/index.js
export function slugify(title) {
    return title.toLowerCase().replace(/\s+/g, "-");
}

$ cat dist/index.d.ts
export declare function slugify(title: string): string;
```

`index.js` is the source with the type annotations erased — real JavaScript a runtime executes. `index.d.ts` is the inverse: the signature with the body removed, the types a consumer's compiler reads. One source file became the two payloads a package ships, and because the manifest's `main` points at `dist/index.js` and `types` at `dist/index.d.ts`, a consumer gets each from the right place. Building with `tsc` like this — and when a bundler does it better — is the whole of [[building-and-bundling]].

```quiz
id: sad-rootdir-outdir
question: "What do `rootDir` and `outDir` do together?"
options:
  - text: "`rootDir` says where the source is, `outDir` where output goes; the compiler mirrors the source structure from one into the other"
    correct: true
  - "`rootDir` is the published folder, `outDir` the source folder"
  - "They are aliases; setting either is enough"
  - "They control which files are type-checked, not where output lands"
explain: "`rootDir` names the source root and `outDir` the output root. The compiler reproduces the source's folder structure under `outDir`, emitting a `.js` (and, with `declaration`, a `.d.ts`) for each input. Pointing them at `src` and `dist` is the standard layout."
```

## files decides what ships

A built package now has both `src` and `dist` on disk, but only one of them belongs on the registry. The `files` field is an allow-list: name the folders and files to publish, and everything else is left out (a few files like `package.json` and the readme are always included). The `slugkit` manifest above has `"files": ["dist"]`. Preview exactly what a publish would upload with `npm pack --dry-run`, which builds the tarball in memory and lists its contents without creating or uploading anything:

```console runnable
$ npm pack --dry-run
```
```text
npm notice Tarball Contents
npm notice 56B dist/index.d.ts
npm notice 88B dist/index.js
npm notice 144B package.json
npm notice total files: 3
```

The tarball holds `dist/index.d.ts`, `dist/index.js`, and `package.json` — and nothing from `src`, no `tsconfig.json`, no scratch files. The `files` allow-list kept the source out, so consumers download only the built code and its types. Without a `files` field (and without an `.npmignore`), the default is to publish almost everything in the folder — including your `src` and config, which is rarely what you want. The alternative, an `.npmignore`, is a deny-list that works the opposite way; `files` is the safer default because a file you forget is excluded rather than leaked.

```quiz
id: sad-files-field
question: "Your package has `src` and `dist` folders. You publish and consumers' installs balloon with your `.ts` source and tests. What is the fix?"
options:
  - text: "Add a `files` allow-list naming only `dist` (or an `.npmignore` excluding the rest), so just the built output ships"
    correct: true
  - "Delete `src` before every publish"
  - "Move the source into `dist`"
  - "Set `\"private\": true` in package.json"
explain: "`files` is an allow-list for the published tarball — `\"files\": [\"dist\"]` ships only the build output. Without it (or an `.npmignore`), npm publishes almost the whole folder. `\"private\": true` would block publishing entirely, which is not what you want for a real package."
```

## Point the entry points at dist

The last rule ties it together: every entry-point field names a file in `dist`, never in `src`. `main` is `dist/index.js`, `types` is `dist/index.d.ts`, an `exports` map routes to `dist/...`. A consumer never sees `src`, so a field pointing there would resolve to nothing on their machine. The build produces `dist`; the manifest advertises `dist`; the `files` list ships `dist`. Keep those three in agreement and the package works.

```mistakes
- **Publishing `src` instead of (or alongside) `dist`.** Consumers run JavaScript. Ship the built `dist`; keep `src` out with a `files` allow-list.
- **Pointing `main` or `types` at a `src/*.ts` file.** That path does not exist in the installed package. Entry points name files in `dist`.
- **Forgetting `"declaration": true`.** Without it `dist` has `.js` but no `.d.ts`, so a `types` pointer aims at a file the build never emitted.
- **Relying on the publish default instead of `files`.** No `files` and no `.npmignore` means almost everything ships. Prefer the allow-list — a forgotten file is excluded, not leaked.
- **Checking `dist` into git out of habit.** Build output is regenerated; it belongs in `.gitignore` and is produced fresh for a publish, not committed.
```

## Practice

```task
id: sad-build-split
title: Build src into dist with declarations
goal: |
  Work in `~/lab/the-project-layout/split`. Put the source in `src/index.ts` (export a function `shout(s: string): string` that returns the string uppercased). Write a `tsconfig.json` with `rootDir` `src`, `outDir` `dist`, and declaration emit on. Build with `tsc -p .`.

  After the build, `dist` must contain both `index.js` and `index.d.ts`. Confirm the declaration is there:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/split/src
hints:
  - 'Set `"rootDir": "src"`, `"outDir": "dist"`, `"declaration": true` in `compilerOptions`.'
  - 'Build the project with `tsc -p .` (no file arguments, so the config applies).'
  - 'After building, check for `dist/index.d.ts`.'
checks:
  - name: The build emits the runtime file
    run: cd /home/learner/lab/the-project-layout/split && tsc -p . && test -f dist/index.js && echo ok
    expect: ok
  - name: The build emits the declaration
    run: cd /home/learner/lab/the-project-layout/split && test -f dist/index.d.ts && echo ok
    expect: ok
  - name: The declaration carries the signature
    run: cd /home/learner/lab/the-project-layout/split && grep -q 'function shout' dist/index.d.ts && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/the-project-layout/split/src
  cd ~/lab/the-project-layout/split
  cat > src/index.ts <<'EOF'
  export function shout(s: string): string {
    return s.toUpperCase()
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "rootDir": "src",
      "outDir": "dist",
      "declaration": true,
      "module": "nodenext"
    },
    "include": ["src"]
  }
  EOF
  tsc -p .
  ls dist
```

```task
id: sad-files-pack
title: Ship only dist with the files field
goal: |
  Still in `~/lab/the-project-layout/split`, add a `package.json` named `shoutkit` whose `files` field publishes only `dist`, with `main` and `types` pointing into `dist`. Use `npm pack --dry-run` to confirm the source is not in the tarball.

  The check greps the dry-run output; `src/` must not appear in it, and `dist/index.js` must. Make the final confirmation print:

  ```
  ships-dist-only
  ```
setup: |
  mkdir -p /home/learner/lab/the-project-layout/split
hints:
  - 'Set `"files": ["dist"]` and point `main`/`types` at `dist/index.js` and `dist/index.d.ts`.'
  - 'Run `npm pack --dry-run` and read the Tarball Contents.'
  - 'A correct allow-list lists `dist/*` and no `src/*`.'
checks:
  - name: The manifest allow-lists dist
    run: cd /home/learner/lab/the-project-layout/split && node -e "console.log(require('./package.json').files.join(','))"
    expect: dist
  - name: The tarball excludes src and includes the built file
    run: cd /home/learner/lab/the-project-layout/split && npm pack --dry-run --json | node -e "const fs=require('fs');let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const files=JSON.parse(s)[0].files.map(f=>f.path);const noSrc=!files.some(p=>p.startsWith('src/'));const hasDist=files.includes('dist/index.js');console.log(noSrc&&hasDist?'ships-dist-only':'wrong')})"
    expect: ships-dist-only
solution: |
  cd ~/lab/the-project-layout/split
  cat > package.json <<'EOF'
  {
    "name": "shoutkit",
    "version": "1.0.0",
    "type": "module",
    "main": "dist/index.js",
    "types": "dist/index.d.ts",
    "files": ["dist"]
  }
  EOF
  npm pack --dry-run
```
