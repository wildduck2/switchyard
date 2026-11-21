---
id: preparing-to-publish
title: "Preparing to publish"
summary: "Before a package reaches the registry, one question decides whether it works on install, which is what exactly ends up in the tarball. This lesson turns the fields that you already know, `exports`, `types` and `files`, into a release checklist. It uses `npm pack --dry-run` to read the exact file list that a publish would upload, and adds a `prepublishOnly` guard that type-checks the project on every publish, so that a broken build never ships."
minutes: 25
objectives:
  - "Read the exact contents of the publish tarball with `npm pack --dry-run`"
  - "Know which files npm always includes and always excludes, and how `files` decides the rest"
  - "Guard a release with a `prepublishOnly` script that runs before every publish, and know when `prepare` fits better"
  - "Set `publishConfig` for the access and registry of a scoped package"
  - "Walk a checklist before publishing that catches the common release mistakes"
sources:
  - title: "npm docs: npm-pack"
    url: https://docs.npmjs.com/cli/v11/commands/npm-pack
  - title: "npm docs: package.json (files, publishConfig)"
    url: https://docs.npmjs.com/cli/v11/configuring-npm/package-json
  - title: "npm docs: scripts (prepublishOnly, prepare, prepack)"
    url: https://docs.npmjs.com/cli/v11/using-npm/scripts
resources:
  - title: "npm docs: npm-publish"
    url: https://docs.npmjs.com/cli/v11/commands/npm-publish
    kind: docs
    note: "The command that a release runs. Its `--dry-run` performs every step except the upload, so you can see the full plan, including the lifecycle scripts, before anything leaves your machine."
  - title: "npm docs: developers guide"
    url: https://docs.npmjs.com/packages-and-modules/contributing-packages-to-the-registry
    kind: reference
    note: "The walkthrough of contributing a package from start to finish, useful as a checklist alongside the one in this lesson."
---

## From layout to release

You already have a correct package. [[the-project-layout]] set the fields of the manifest, which are `type`, the `exports` map and its conditions, the `types` pointer, the split between `src` and `dist` and the `files` allow-list. [[building-and-bundling]] produced the `dist` folder that those fields point at. Publishing adds nothing new to the package. It is a step of checking, followed by the upload.

The checking is the part that prevents broken releases, and it comes down to one question, which is what exactly reaches the registry. A publish uploads a tarball, and consumers install that tarball. Anything missing from it becomes a broken install for every consumer, such as a `dist` that you forgot to build, a `README` that you forgot to write or a file left out of `files`. So before you publish, you read the tarball.

## Read the tarball before you ship it

`npm pack --dry-run` builds the publish tarball in memory and prints its file list, without creating or uploading anything. It is the most useful command to run before a publish. Build the package first, then look.

```console runnable
$ mkdir -p ~/lab/publishing-a-package/release-demo/src

$ cd ~/lab/publishing-a-package/release-demo

$ cat > src/index.ts <<'EOF'
/** Join path segments with a single slash. */
export function joinPath(...parts: string[]): string {
  return parts.join("/").replace(/\/+/g, "/")
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "declaration": true,
    "target": "es2023",
    "strict": true
  },
  "include": ["src"]
}
EOF

$ cat > package.json <<'EOF'
{
  "name": "@acme/kit",
  "version": "1.3.0",
  "description": "A small typed utility kit",
  "type": "module",
  "exports": {
    ".": {
      "types": "./dist/index.d.ts",
      "import": "./dist/index.js"
    }
  },
  "files": ["dist"],
  "scripts": {
    "build": "tsc -p .",
    "prepublishOnly": "tsc -p . --noEmit"
  },
  "license": "MIT"
}
EOF

$ printf '# @acme/kit\n\nA small typed utility kit.\n' > README.md

$ printf 'const scratch = 1\n' > notes.ts

$ tsc -p .
```

These commands print nothing. `tsc -p .` builds `dist/index.js` and `dist/index.d.ts`. The comment above `joinPath` is copied into `dist/index.d.ts`, so editors show it to consumers when they hover over the function. The folder also holds a `README.md` and a stray `notes.ts`. Now see what a publish would upload.

```console runnable
$ npm pack --dry-run
```
```text
npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 40B README.md
npm notice 109B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 349B package.json
npm notice Tarball Details
npm notice name: @acme/kit
npm notice version: 1.3.0
npm notice filename: acme-kit-1.3.0.tgz
npm notice package size: 504 B
npm notice unpacked size: 633 B
npm notice shasum: a940a28dfb55e59122a3fb4085b92e1c660e54fa
npm notice integrity: sha512-CUuPSxCSX3M1G[...]7da1Y/2SuEr7A==
npm notice total files: 4
npm notice
acme-kit-1.3.0.tgz
```

The bare `npm notice` lines frame the report. The package line gives the name and version that the tarball would carry. Under `Tarball Contents`, each line is one file with its size in bytes. There are four, which are the built `dist/index.js` and `dist/index.d.ts`, the `README.md` and `package.json`.

Under `Tarball Details`, the name and version repeat. The `filename` is the name of the file that a real `npm pack` would write, with the `@` dropped and the `/` of the scope turned into `-`. The `package size` is the compressed tarball, and the `unpacked size` is the four file sizes added up, `40 + 109 + 135 + 349 = 633`. The `shasum` and `integrity` lines are SHA-1 and SHA-512 hashes of the tarball, and npm cuts the middle out of the long one with `[...]`. Change any byte in any file, and both hashes change, so they move as the versions of `tsc` and npm in the lab move. The last line, on its own, is the filename again. It is the only line printed on standard output, and with `--dry-run` no file is written.

The `notes.ts` scratch file is not there, and neither are `src`, `tsconfig.json` or `node_modules`. That is the `files: ["dist"]` allow-list doing its job, plus the rules of npm about what is always kept and always dropped.

## What npm always includes and always excludes

The tarball is not only whatever `files` lists. npm applies three rules.

- Some files are always included, whatever `files` says. These are `package.json`, the `README`, the `LICENSE` or `LICENCE`, the file named by `main` and the files named by `bin`. The `README` and `LICENSE` match in any case and with any extension. You cannot leave these out by accident.
- Some files are always excluded, whatever `files` says. These include `node_modules`, `.git`, `.npmrc`, `package-lock.json` and a handful of editor and system files, such as `.DS_Store`. You cannot ship these by accident.
- `files` decides everything else, if you have it. It is an allow-list, so only what you name ships. Without it, npm reads `.npmignore`, or `.gitignore` if there is no `.npmignore`, as a deny-list, and everything ships except what you name.

That is why `README.md` appeared even though `files` only named `dist`, and why `notes.ts` did not. Prefer `files` over `.npmignore`. With an allow-list, a file that you forget is left out of the tarball. With a deny-list, a file that you forget is leaked to the registry. A missing file is a bug report, while a leaked secret is an incident.

```quiz
id: ptp-pack-dry-run
question: "What does `npm pack --dry-run` give you that reading `package.json` does not?"
options:
  - text: "The exact list of files that a publish would upload, because npm has already applied the `files` allow-list and its own rules about what it always includes and excludes"
    correct: true
  - "A faster publish, because the tarball is cached"
  - "The list of the dependencies of the package, because it resolves them"
  - "A check that the version number is unused on the registry, because it asks the registry"
explain: "`npm pack --dry-run` assembles the real tarball in memory and prints its contents. You see the net result of `files` plus the built-in rules of npm, which is the exact set of files that consumers would receive, without creating or uploading anything."
```

## A guard that runs before every publish

A dry run shows what ships, but it does not stop you from publishing a broken build. That is the job of a lifecycle script. npm runs certain scripts on its own around a publish, and the most important one for a typed package is `prepublishOnly`. It runs on `npm publish`, and only then, never on install. Point it at a type-check, and a package that does not type-check cannot reach the registry.

The `@acme/kit` manifest above has `"prepublishOnly": "tsc -p . --noEmit"`. A publish dry run runs the lifecycle scripts too, so you can watch it fire.

```console
$ npm publish --dry-run

> @acme/kit@1.3.0 prepublishOnly
> tsc -p . --noEmit

npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 40B README.md
npm notice 109B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 349B package.json
npm notice Tarball Details
npm notice name: @acme/kit
npm notice version: 1.3.0
npm notice filename: acme-kit-1.3.0.tgz
npm notice package size: 504 B
npm notice unpacked size: 633 B
npm notice shasum: a940a28dfb55e59122a3fb4085b92e1c660e54fa
npm notice integrity: sha512-CUuPSxCSX3M1G[...]7da1Y/2SuEr7A==
npm notice total files: 4
npm notice
npm warn publish This command requires you to be logged in to https://registry.npmjs.org/ (dry-run)
npm notice Publishing to https://registry.npmjs.org/ with tag latest and default access (dry-run)
+ @acme/kit@1.3.0
```

The first two lines starting with `>` are npm announcing a script. The first names the package and the script, `prepublishOnly`, and the second is the command that it runs, `tsc -p . --noEmit`. The type-check printed nothing, so npm carried on. The tarball report is the same one that `npm pack` printed. The `npm warn publish` line says that this machine is not logged in to the registry, which is true in the lab. A dry run only warns about it, while a real publish would stop there. The `Publishing to` line names the registry, the dist-tag, `latest`, and the access level, and `(dry-run)` says that nothing was sent. The `+` line is what a real publish prints on success. Here it only shows what would have been published.

Now break the source, and the guard stops the publish.

```console
$ printf 'export const port: number = "8080"\n' > src/broken.ts

$ npm publish --dry-run

> @acme/kit@1.3.0 prepublishOnly
> tsc -p . --noEmit

src/broken.ts(1,14): error TS2322: Type 'string' is not assignable to type 'number'.
npm error code 1
npm error path /home/learner/lab/publishing-a-package/release-demo
npm error command failed
npm error command sh -c tsc -p . --noEmit
npm error A complete log of this run can be found in: /home/learner/.npm/_logs/2026-11-19T14_34_52_785Z-debug-0.log

$ echo $?
1

$ rm src/broken.ts
```

The type-check fails with TS2322 on `port`, and npm stops there. `npm error code 1` is the exit status of `tsc`, the next two lines name the folder and the command that failed, and the last line points at a debug log whose name is the time of the run, so it changes every time. No tarball report appears, and no `Publishing to` line. npm then exits with `1` too. Removing `src/broken.ts` puts the package back the way it was.

The related hooks, in the order that they run on a publish, are these.

- `prepublishOnly` is your gate before release, for a type-check, tests and lint. It runs only on publish.
- `prepack` runs before the tarball is assembled, on `npm pack` and on `npm publish`.
- `prepare` runs on `npm pack`, on `npm publish` and on a plain `npm install` with no arguments. It also runs when someone installs your package straight from a git URL. Put the build here if consumers might install from git, and put the checks that only matter for a release in `prepublishOnly`.

A full `npm publish` runs `prepublishOnly`, `prepack`, `prepare`, `postpack`, `publish` and `postpublish`, in that order, and a dry run runs all six. `npm pack` runs only `prepack`, `prepare` and `postpack`.

A common, safe setup is `"prepare": "npm run build"`, so that a git install builds `dist`, plus `"prepublishOnly": "npm run typecheck && npm test"`, so that a release from the registry is gated on a passing check.

## publishConfig for scoped packages

A scoped package such as `@acme/kit` is private by default on the public registry. That is the `default access` in the dry run above, and on a free account the first real publish fails unless you say otherwise. Rather than remember a `--access public` flag every time, put it in the manifest with `publishConfig`.

```json
{
  "name": "@acme/kit",
  "version": "1.3.0",
  "publishConfig": {
    "access": "public"
  }
}
```

With that field added, the last lines of `npm publish --dry-run` change to say so.

```text
npm notice Publishing to https://registry.npmjs.org/ with tag latest and public access (dry-run)
+ @acme/kit@1.3.0
```

`publishConfig` holds settings that apply only at publish time. `access` is `public` or `restricted`, and `registry` names a private or company registry to use instead of the public one. Pinning the registry here is a safety measure. It stops an accidental `npm publish` from pushing a private package to the public registry because your shell happened to have the wrong default.

```mistakes
- **Publishing without a dry run.** npm limits unpublishing, and it never lets you reuse a version number, even after an unpublish, so a tarball missing its `dist` ships broken to everyone. Run `npm pack --dry-run` or `npm publish --dry-run`, and read the file list first.
- **Assuming that `files` controls everything.** `package.json`, the README, the LICENSE and the files named by `main` and `bin` are always included, and `node_modules` and `.git` are always excluded. `files` decides only the rest.
- **Putting the build in `prepublishOnly` when consumers install from git.** `prepublishOnly` does not run on a git install, so `dist` would be missing. Build in `prepare`, and keep the gates that only matter for a release in `prepublishOnly`.
- **Forgetting that a scoped package is private by default.** The first `npm publish` of `@scope/name` fails without `--access public` or `publishConfig.access: "public"`.
- **Shipping source maps or `.ts` with a package that ships only `dist`.** A declaration map that points at `src` is useless once `src` is excluded. Ship it only if you also ship the sources that it references.
```

## Practice

```task
id: ptp-verify-tarball
title: Make a release ship exactly the right files
goal: |
  Work in `~/lab/publishing-a-package/shipit`. Build a package, `@tools/stringz`, from `src/index.ts`, which exports `shout(s: string): string` and returns the string upper-cased.

  - The `tsconfig.json` sets `rootDir` to `src` and `outDir` to `dist`, and turns on declaration emit.
  - The `package.json` sets `"type": "module"`, has an `exports` map with `types` and `import` conditions into `dist`, has a `files` allow-list of only `dist` and has a `prepublishOnly` script that runs `tsc -p . --noEmit`.

  Build it, then confirm with `npm pack --dry-run` that the tarball ships `dist/index.js` and `dist/index.d.ts` but none of your `src` or config.

  One check runs `tsc -p .`, confirms that `dist/index.js` and `dist/index.d.ts` exist, and prints `built`. One reads the manifest, and prints `true` when `files` is exactly `dist` and `prepublishOnly` contains `--noEmit`. The last reads the file list from `npm pack --dry-run --json`, and prints `ships-dist-only` when both `dist` files are there and nothing from `src/` is.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/shipit/src
hints:
  - 'Set `"files": ["dist"]`, so that only built output ships. The README and `package.json` are added on their own.'
  - 'The `exports` entry needs `types` first, then `import`, both pointing into `dist`.'
  - 'Add `"prepublishOnly": "tsc -p . --noEmit"` under `scripts`.'
  - 'Verify with `npm pack --dry-run`, or with `npm pack --dry-run --json` to read the list from a script.'
checks:
  - name: The build emits runtime and declaration
    run: cd /home/learner/lab/publishing-a-package/shipit && tsc -p . && test -f dist/index.js && test -f dist/index.d.ts && echo built
    expect: built
  - name: The manifest allow-lists only dist and guards with prepublishOnly
    run: cd /home/learner/lab/publishing-a-package/shipit && node -e "const p=require('./package.json');console.log(p.files.join(',')==='dist' && /noEmit/.test(p.scripts.prepublishOnly))"
    expect: 'true'
  - name: The tarball ships dist and excludes src
    run: cd /home/learner/lab/publishing-a-package/shipit && npm pack --dry-run --json | node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const f=JSON.parse(s)[0].files.map(x=>x.path);console.log(f.includes('dist/index.js')&&f.includes('dist/index.d.ts')&&!f.some(p=>p.startsWith('src/'))?'ships-dist-only':'wrong')})"
    expect: ships-dist-only
solution: |
  mkdir -p ~/lab/publishing-a-package/shipit/src
  cd ~/lab/publishing-a-package/shipit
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
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "declaration": true,
      "target": "es2023",
      "strict": true
    },
    "include": ["src"]
  }
  EOF
  cat > package.json <<'EOF'
  {
    "name": "@tools/stringz",
    "version": "1.0.0",
    "type": "module",
    "exports": {
      ".": {
        "types": "./dist/index.d.ts",
        "import": "./dist/index.js"
      }
    },
    "files": ["dist"],
    "scripts": {
      "prepublishOnly": "tsc -p . --noEmit"
    },
    "license": "MIT"
  }
  EOF
  tsc -p .
  npm pack --dry-run
```

```task
id: ptp-keep-scratch-out
title: Prove a scratch file stays out of the tarball
goal: |
  Still in `~/lab/publishing-a-package/shipit`, put a scratch file, `secret.ts`, in the project root, with any content. Because `files` allow-lists only `dist`, it must not appear in the tarball. Confirm with `npm pack --dry-run`.

  The check writes `secret.ts` itself, then reads the file list from `npm pack --dry-run --json`. `secret.ts` must be absent and `dist/index.js` present, and then it prints:

  ```
  excluded
  ```
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/shipit
hints:
  - 'An allow-list leaves out anything that is not under `dist` and is not one of the files that npm always includes, so you do not need to edit anything to exclude `secret.ts`.'
  - 'Use `npm pack --dry-run --json` and check the `files` array.'
checks:
  - name: The scratch file exists on disk but not in the tarball
    run: cd /home/learner/lab/publishing-a-package/shipit && printf 'const k = "scratch"\n' > secret.ts && npm pack --dry-run --json | node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const f=JSON.parse(s)[0].files.map(x=>x.path);console.log(!f.includes('secret.ts')&&f.includes('dist/index.js')?'excluded':'leaked')})"
    expect: excluded
solution: |
  cd ~/lab/publishing-a-package/shipit
  printf 'const k = "scratch"\n' > secret.ts
  npm pack --dry-run
  # dist/* is listed and secret.ts is not, because files allow-lists only dist
```
