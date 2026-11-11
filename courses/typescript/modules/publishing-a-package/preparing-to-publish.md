---
id: preparing-to-publish
title: "Preparing to publish"
summary: "Before a package reaches the registry, one question decides whether it works on install: what exactly ends up in the tarball. This lesson turns the fields you already know — `exports`, `types`, `files` — into a release checklist, uses `npm pack --dry-run` to read the exact file list a publish would upload, and adds a `prepublishOnly` guard that type-checks the project on every publish so a broken build never ships."
minutes: 25
objectives:
  - "Read the exact contents of the publish tarball with `npm pack --dry-run`"
  - "Know which files npm always includes and always excludes, and how `files` decides the rest"
  - "Guard a release with a `prepublishOnly` (or `prepare`) script that runs before every publish"
  - "Set `publishConfig` for a scoped package's access and registry"
  - "Walk a pre-publish checklist that catches the common release mistakes"
sources:
  - title: "npm docs: npm-pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
  - title: "npm docs: package.json (files, publishConfig)"
    url: https://docs.npmjs.com/cli/v10/configuring-npm/package-json
  - title: "npm docs: scripts (prepublishOnly, prepare, prepack)"
    url: https://docs.npmjs.com/cli/v10/using-npm/scripts
resources:
  - title: "npm docs: npm-publish"
    url: https://docs.npmjs.com/cli/v10/commands/npm-publish
    kind: docs
    note: "The command a release runs. Its `--dry-run` performs every step except the upload, so you can see the full plan — including lifecycle scripts — before anything leaves your machine."
  - title: "npm docs: developers guide"
    url: https://docs.npmjs.com/packages-and-modules/contributing-packages-to-the-registry
    kind: reference
    note: "The end-to-end walkthrough of contributing a package, useful as a checklist alongside the one in this lesson."
---

## From layout to release

You have a correct package already. [[the-project-layout]] set the manifest fields — `type`, the `exports` map and its conditions, the `types` pointer, the `src`/`dist` split and the `files` allow-list — and [[building-and-bundling]] produced the `dist` those fields point at. Publishing adds nothing new to the package; it is a verification step and a ceremony.

The verification is the part that actually prevents broken releases, and it reduces to one question: **what exactly reaches the registry?** A publish uploads a tarball, consumers install that tarball, and anything missing from it — a `dist` you forgot to build, a `README` you forgot to write, a file left out of `files` — becomes a broken install for every consumer. So before you publish, you read the tarball.

## Read the tarball before you ship it

`npm pack --dry-run` builds the publish tarball in memory and prints its file list without creating or uploading anything. It is the single most useful pre-publish command. Build the package first, then look:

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

The project builds `dist/index.js` and `dist/index.d.ts`. There is also a stray `notes.ts` in the folder and a `README.md`. Now see what a publish would actually upload:

```console runnable
$ npm pack --dry-run
```
```text
npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 40B README.md
npm notice 253B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 349B package.json
npm notice Tarball Details
npm notice name: @acme/kit
npm notice version: 1.3.0
npm notice filename: acme-kit-1.3.0.tgz
npm notice package size: 575 B
npm notice unpacked size: 777 B
npm notice total files: 4
npm notice
acme-kit-1.3.0.tgz
```

Four files: the built `dist/index.js` and `dist/index.d.ts`, the `README.md`, and `package.json`. The `notes.ts` scratch file is **not** there, and neither is `src`, `tsconfig.json`, or `node_modules`. That is the `files: ["dist"]` allow-list doing its job — plus npm's own rules about what is always kept and always dropped.

## What npm always includes and always excludes

The tarball is not just whatever `files` lists. npm layers three rules:

- **Always included**, whatever `files` says: `package.json`, the `README` (any case/extension), the `LICENSE`/`LICENCE`, and the file named by `main`. You cannot accidentally exclude these.
- **Always excluded**, whatever `files` says: `node_modules`, `.git`, `.npmrc`, `package-lock.json`, and a handful of dotfiles and junk files. You cannot accidentally ship these.
- **Everything else** is decided by `files` if you have it (an allow-list — only what you name ships), or by `.npmignore`/`.gitignore` if you don't (a deny-list — everything ships except what you name).

That is why the `README.md` appeared even though `files` only named `dist`, and why `notes.ts` did not. Prefer `files` over `.npmignore`: with an allow-list, a file you forget is left out of the tarball; with a deny-list, a file you forget is leaked to the registry. A missing file is a bug report; a leaked secret is an incident.

```quiz
id: ptp-pack-dry-run
question: "What does `npm pack --dry-run` give you that reading `package.json` does not?"
options:
  - text: "The exact list of files a publish would upload, after npm applies the `files` allow-list and its always-include/always-exclude rules"
    correct: true
  - "A faster publish, because the tarball is cached"
  - "The list of the package's dependencies"
  - "A check that the version number is unused on the registry"
explain: "`npm pack --dry-run` assembles the real tarball in memory and prints its contents, so you see the net result of `files` plus npm's built-in rules — the actual bytes consumers would receive — without creating or uploading anything."
```

## A guard that runs before every publish

A dry-run shows what ships, but it does not stop you publishing a broken build. That is the job of a lifecycle script. npm runs certain scripts automatically around a publish, and the most important for a typed package is `prepublishOnly` — it runs on `npm publish` (and only then, not on install). Point it at a type-check and a broken package can never reach the registry.

The `@acme/kit` manifest above has `"prepublishOnly": "tsc -p . --noEmit"`. Watch it fire during a publish dry-run (which runs the lifecycle scripts too):

```console
$ npm publish --dry-run

> @acme/kit@1.3.0 prepublishOnly
> tsc -p . --noEmit

npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 40B README.md
npm notice 253B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 349B package.json
npm notice total files: 4
npm notice
npm notice Publishing to https://registry.npmjs.org/ with tag latest and default access (dry-run)
+ @acme/kit@1.3.0
```

The first thing printed is `prepublishOnly` running `tsc -p . --noEmit`. If the type-check fails, npm stops with a non-zero exit and nothing is published. The related hooks, in the order they run on a publish, are:

- `prepublishOnly` — your pre-flight gate (type-check, tests, lint). Runs only on publish.
- `prepack` — runs just before the tarball is assembled, on `npm pack` and `npm publish`.
- `prepare` — runs on `npm pack`, `npm publish`, **and** a plain `npm install` with no arguments, and when someone installs your package straight from a git URL. Put the build here if consumers might install from git; put release-only checks in `prepublishOnly`.

A common, safe setup is `"prepare": "npm run build"` (so a git install builds `dist`) plus `"prepublishOnly": "npm run typecheck && npm test"` (so a registry release is gated on a green check).

## publishConfig for scoped packages

A scoped package like `@acme/kit` is **private by default** on the public registry — the first publish fails unless you say otherwise. Rather than remember a `--access public` flag every time, bake it into the manifest with `publishConfig`:

```console
$ cat package.json
{
  "name": "@acme/kit",
  "version": "1.3.0",
  "publishConfig": {
    "access": "public"
  }
}
```

`publishConfig` holds settings that apply only at publish time: `access` (`public` or `restricted`), and `registry` if the package goes to a private or company registry instead of the public one. Pinning the registry here is a safety measure — it stops an accidental `npm publish` from pushing a private package to the public registry because your shell happened to have the wrong default.

```mistakes
- **Publishing without a dry-run.** You cannot un-publish freely, so a tarball missing its `dist` ships broken to everyone. Always run `npm pack --dry-run` (or `npm publish --dry-run`) and read the file list first.
- **Assuming `files` controls everything.** `package.json`, the README, the LICENSE and `main` are always included; `node_modules` and `.git` are always excluded. `files` only decides the rest.
- **Putting the build in `prepublishOnly` when consumers install from git.** `prepublishOnly` does not run on a git install, so `dist` would be missing. Build in `prepare`; keep release-only gates in `prepublishOnly`.
- **Forgetting a scoped package is private by default.** The first `npm publish` of `@scope/name` fails without `--access public` or `publishConfig.access: "public"`.
- **Shipping source maps or `.ts` with a `dist`-only package.** A `declaration` map that points at `src` is useless once `src` is excluded. Ship it only if you also ship the sources it references.
```

## Practice

```task
id: ptp-verify-tarball
title: Make a release ship exactly the right files
goal: |
  Work in `~/lab/publishing-a-package/shipit`. Build a package `@tools/stringz` from `src/index.ts` (export `shout(s: string): string` returning the string uppercased) with `rootDir` `src`, `outDir` `dist`, declaration emit on. Write a `package.json` that is `type: module`, has an `exports` map with `types` and `import` conditions into `dist`, a `files` allow-list of only `dist`, and a `prepublishOnly` script that runs `tsc -p . --noEmit`.

  Build it, then confirm with `npm pack --dry-run` that the tarball ships `dist/index.js` and `dist/index.d.ts` but none of your `src` or config.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/shipit/src
hints:
  - 'Set `"files": ["dist"]` so only built output ships; the README and package.json are added automatically.'
  - 'The `exports` entry needs `types` first, then `import`, both pointing into `dist`.'
  - 'Add `"prepublishOnly": "tsc -p . --noEmit"` under `scripts`.'
  - 'Verify with `npm pack --dry-run` (or `--dry-run --json` to script the check).'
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
  Still in `~/lab/publishing-a-package/shipit`, drop a `secret.ts` scratch file in the project root (any content). Because `files` allow-lists only `dist`, it must not appear in the tarball. Confirm with `npm pack --dry-run`.

  The check greps the dry-run file list; `secret.ts` must be absent and `dist/index.js` present. Print:

  ```
  excluded
  ```
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/shipit
hints:
  - 'An allow-list means anything not under `dist` (and not an always-included file) is left out — you do not need to edit anything to exclude `secret.ts`.'
  - 'Use `npm pack --dry-run --json` and check the `files` array.'
checks:
  - name: The scratch file exists on disk but not in the tarball
    run: cd /home/learner/lab/publishing-a-package/shipit && printf 'const k = "scratch"\n' > secret.ts && npm pack --dry-run --json | node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{const f=JSON.parse(s)[0].files.map(x=>x.path);console.log(!f.includes('secret.ts')&&f.includes('dist/index.js')?'excluded':'leaked')})"
    expect: excluded
solution: |
  cd ~/lab/publishing-a-package/shipit
  printf 'const k = "scratch"\n' > secret.ts
  npm pack --dry-run
  # dist/* is listed; secret.ts is not, because files allow-lists only dist
```
