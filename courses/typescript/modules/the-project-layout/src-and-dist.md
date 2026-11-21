---
id: src-and-dist
title: "src and dist"
summary: "You write TypeScript in `src`, and you publish compiled JavaScript from `dist`, never the other way around. This split is the backbone of a package. `rootDir` and `outDir` tell the compiler to mirror `src` into `dist` as `.js` and `.d.ts` files. The `files` field, or an `.npmignore`, decides which of those folders reaches the registry, and the entry point fields point at `dist`, not `src`. This lesson runs a real build, reads the emitted `.js` and `.d.ts` and uses `npm pack` to prove that only `dist` ships."
minutes: 25
objectives:
  - "Separate TypeScript source in `src` from compiled output in `dist`"
  - "Mirror `src` into `dist` with `rootDir` and `outDir`"
  - "Emit `.js` and `.d.ts` together and read what the compiler produced"
  - "Control the published tarball with the `files` field"
  - "Point the entry point fields at `dist`, never `src`"
sources:
  - title: "TSConfig Reference: outDir"
    url: https://www.typescriptlang.org/tsconfig/#outDir
  - title: "TSConfig Reference: rootDir"
    url: https://www.typescriptlang.org/tsconfig/#rootDir
  - title: "npm Docs: package.json files"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json#files
resources:
  - title: "npm Docs: npm pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
    kind: docs
    note: "The command that this lesson uses to preview the published tarball. `--dry-run` lists what would be included without creating or uploading anything, which is the surest way to check `files` before you publish."
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
    kind: reference
    note: "The flag that emits a `.d.ts` beside each `.js`, so that a published `dist` carries both the runtime code and the types that projects resolve through the `types` field."
---

## Source in, build out

A TypeScript package has two kinds of file that must never be confused. The `.ts` *source* is what you edit, and the `.js` and `.d.ts` *build output* is what a project runs and type-checks against. The convention that keeps them apart is two folders, `src` for everything you write and `dist` for everything the compiler produces. You edit `src` and publish `dist`, and the compiler is the one-way bridge between them.

It is one way because the projects that install your package should never receive your `.ts` files. Shipping source would force every one of them to compile it with your exact settings, and it would expose your implementation. Instead, you compile once and ship the result.

## Mirroring src into dist

Two compiler options connect the folders. `rootDir` names where the source lives, and `outDir` names where the output goes, and the compiler mirrors the structure of one into the other. Here is a `tsconfig.json` that builds `src` into `dist` and emits declarations:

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

These commands print nothing. They write one source file, the config and a manifest whose `main` and `types` point into `dist`. Now run the build. `tsc -p .` compiles the project that `tsconfig.json` describes, with no file arguments, so it applies every option in the config:

```console runnable
$ tsc -p .

$ ls dist
index.d.ts
index.js
```

`tsc` prints nothing when the build succeeds, and `ls` shows that the compiler mirrored `src/index.ts` into two files under `dist`. `index.js` is the runtime code, and `index.d.ts` is the declaration, emitted because of `"declaration": true`. Read them:

```console runnable
$ cat dist/index.js
export function slugify(title) {
    return title.toLowerCase().replace(/\s+/g, "-");
}

$ cat dist/index.d.ts
export declare function slugify(title: string): string;
```

`index.js` is the source with the type annotations erased, the real JavaScript that a runtime executes. The compiler also printed it with four-space indents and semicolons, its own output style. `index.d.ts` is the inverse, the signature with the body removed, which is what the compiler of a project that installs the package reads. One source file became the two payloads that a package ships. The `main` of the manifest points at `dist/index.js` and `types` at `dist/index.d.ts`, so each tool gets its file from the right place. [[building-and-bundling]] covers building with `tsc` like this, and when a bundler does it better.

```quiz
id: sad-rootdir-outdir
question: "What do `rootDir` and `outDir` do together?"
options:
  - text: "They mirror the source into the output, because `rootDir` is where the source is and `outDir` is where output goes"
    correct: true
  - "They publish the source, because `rootDir` is the published folder and `outDir` is the source"
  - "Nothing different, because they are aliases and either one is enough"
  - "They pick the checked files, because they control type-checking, not where output lands"
explain: "`rootDir` names the source root, and `outDir` names the output root. The compiler reproduces the folder structure of the source under `outDir` and emits a `.js` for each input, plus a `.d.ts` with `declaration`. Pointing them at `src` and `dist` is the standard layout."
```

## files decides what ships

A built package now has both `src` and `dist` on disk, but only one of them belongs on the registry. The `files` field is an allow list. You name the folders and files to publish, and everything else is left out, except a few files such as `package.json` and the readme, which npm always includes. The `slugkit` manifest above has `"files": ["dist"]`. Preview what a publish would upload with `npm pack --dry-run`, which builds the tarball in memory and lists its contents without creating or uploading anything:

```console runnable
$ npm pack --dry-run
```
```text
npm notice
npm notice 📦  slugkit@1.0.0
npm notice Tarball Contents
npm notice 56B dist/index.d.ts
npm notice 88B dist/index.js
npm notice 144B package.json
npm notice Tarball Details
npm notice name: slugkit
npm notice version: 1.0.0
npm notice filename: slugkit-1.0.0.tgz
npm notice package size: 315 B
npm notice unpacked size: 288 B
npm notice shasum: c4177d7a3acc7d3fdbe5e8cfc14e6413ef6fa6d0
npm notice integrity: sha512-LhKYpDB6tTgFx[...]JMDDI746TwsbA==
npm notice total files: 3
npm notice
slugkit-1.0.0.tgz
```

The first block names the package and version. Under `Tarball Contents`, each line gives the size of one file in bytes, and the tarball holds `dist/index.d.ts`, `dist/index.js` and `package.json`. Nothing comes from `src`, and there is no `tsconfig.json` and no scratch file. `Tarball Details` gives the name of the file that a real pack would write, its compressed size and its unpacked size. The `shasum` and `integrity` lines are checksums of the tarball, and npm shortens the long `integrity` hash with `[...]`. The last line is the file name again, printed even though a dry run writes nothing. The `files` allow list kept the source out, so a project that installs the package downloads only the built code and its types. Without a `files` field or an `.npmignore`, npm publishes almost everything in the folder, including your `src` and config, which is rarely what you want. An `.npmignore` is a deny list that works the opposite way. `files` is the safer default, because a file that you forget is left out rather than leaked.

```quiz
id: sad-files-field
question: "Your package has `src` and `dist` folders. You publish, and every install now downloads your `.ts` source and tests. What is the fix?"
options:
  - text: "A `files` allow list that names only `dist`, because then only the built output ships"
    correct: true
  - "Deleting `src` before every publish, because npm skips missing folders"
  - "Moving the source into `dist`, because `dist` is what ships"
  - "Setting `\"private\": true`, because private packages ship less"
explain: "`files` is an allow list for the published tarball, and `\"files\": [\"dist\"]` ships only the build output. An `.npmignore` that excludes the rest also works. Without either, npm publishes almost the whole folder. `\"private\": true` blocks publishing entirely, which is not what you want for a real package."
```

## Point the entry points at dist

The last rule ties it together. Every entry point field names a file in `dist`, never in `src`. `main` is `dist/index.js`, `types` is `dist/index.d.ts`, and an `exports` map points into `dist`. A project that installs the package never sees `src`, so a field that points there resolves to nothing. The build produces `dist`, the manifest advertises `dist` and the `files` list ships `dist`. Keep those three in agreement, and the package works.

```mistakes
- **Publishing `src` instead of `dist`, or beside it.** Projects run JavaScript. Ship the built `dist`, and keep `src` out with a `files` allow list.
- **Pointing `main` or `types` at a `src/*.ts` file.** That path does not exist in the installed package. Entry points name files in `dist`.
- **Forgetting `"declaration": true`.** Without it, `dist` has `.js` but no `.d.ts`, so a `types` pointer aims at a file that the build never emitted.
- **Relying on the publish default instead of `files`.** No `files` and no `.npmignore` means that almost everything ships. Prefer the allow list, because a forgotten file is left out, not leaked.
- **Committing `dist` to git out of habit.** Build output is regenerated, so it belongs in `.gitignore` and is produced fresh for a publish.
```

## Practice

```task
id: sad-build-split
title: Build src into dist with declarations
goal: |
  Work in `~/lab/the-project-layout/split`. Put the source in `src/index.ts`, which exports a function `shout(s: string): string` that returns the string in upper case. Write a `tsconfig.json` with `rootDir` set to `src`, `outDir` set to `dist` and declaration emit on. Build with `tsc -p .`.

  One check runs `tsc -p .` and makes sure that `dist/index.js` exists. Another makes sure that `dist/index.d.ts` exists, and a third looks for `function shout` in it.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/split/src
hints:
  - 'Set `"rootDir": "src"`, `"outDir": "dist"` and `"declaration": true` in `compilerOptions`.'
  - 'Build the project with `tsc -p .` and no file arguments, so that the config applies.'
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
  Work in `~/lab/the-project-layout/split`. Add a `package.json` named `shoutkit` whose `files` field publishes only `dist`, with `main` and `types` pointing into `dist`. Use `npm pack --dry-run` to confirm that the source is not in the tarball.

  One check reads the `files` field, which must be `dist` alone. Another reads the JSON output of `npm pack --dry-run --json` and prints `ships-dist-only` only when no path starts with `src/` and `dist/index.js` is included.
setup: |
  mkdir -p /home/learner/lab/the-project-layout/split
hints:
  - 'Set `"files": ["dist"]`, and point `main` and `types` at `dist/index.js` and `dist/index.d.ts`.'
  - 'Run `npm pack --dry-run` and read the Tarball Contents.'
  - 'A correct allow list gives `dist/*` and no `src/*`.'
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
