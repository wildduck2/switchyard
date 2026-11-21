---
id: supporting-consumers
title: "Supporting consumers"
summary: "Your own tests type-check your source, but consumers type-check the emitted `.d.ts` that they reach through your `exports` map, a different surface that your passing tests never touch. This lesson closes that gap with a consumer smoke test. You pack the real tarball, install it into a throwaway project and type-check and run it exactly as a user would. Then a regression that the package's own tests pass straight through is caught by the installed consumer, and the lesson turns that check into a CI matrix."
minutes: 26
objectives:
  - "Explain why the tests of a package do not prove that its installed types work"
  - "Pack the real tarball, install it into a consumer and type-check it"
  - "Catch a regression in the types that the tests of the package miss"
  - "Run the consumer check across several `tsconfig` setups as a CI matrix"
  - "Keep a real example consumer in the repository as an ongoing guard"
sources:
  - title: "npm docs: npm-pack"
    url: https://docs.npmjs.com/cli/v11/commands/npm-pack
  - title: "npm docs: npm-install (installing a local tarball)"
    url: https://docs.npmjs.com/cli/v11/commands/npm-install
  - title: "TypeScript Handbook: Choosing compiler options (for libraries)"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
resources:
  - title: "are-the-types-wrong (CLI)"
    url: https://github.com/arethetypeswrong/arethetypeswrong.github.io
    kind: reference
    note: "A tool to add to the consumer check in CI. `attw --pack .` audits how the types in the tarball resolve for each kind of consumer, which is the automated form of the matrix in this lesson."
  - title: "publint"
    url: https://publint.dev/
    kind: docs
    note: "Lints the publish configuration of a package, such as `exports`, `types` and file paths, and reports common mistakes before consumers hit them."
---

## Your passing tests do not cover the install

When your test suite runs, it imports your package from `src`, with your `tsconfig`. A consumer does something different. They install your tarball and import the emitted `.d.ts`, resolved through your `exports` map, under their own `tsconfig`. Your own tests never touch that surface. A broken `exports` path, a missing `types` condition or a declaration that does not match the runtime can all pass your suite and fail on install.

The fix is a *consumer smoke test*. Build the exact tarball that you would publish and install it into a throwaway project. Then type-check and run it the way a user would. It is cheap, and it is the only test that sees what consumers see. [[testing]] built the unit tests of a package, and this test sits one layer further out, on the published artifact.

## Install the exact bytes

Pack the package to a `.tgz`, the same tarball that a publish would upload, then install that file into a fresh consumer.

```console runnable
$ mkdir -p ~/lab/publishing-a-package/sc/kit/src

$ cd ~/lab/publishing-a-package/sc/kit

$ cat > package.json <<'EOF'
{
  "name": "@acme/kit",
  "version": "1.3.0",
  "type": "module",
  "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },
  "files": ["dist"],
  "license": "MIT"
}
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "nodenext", "moduleResolution": "nodenext", "declaration": true, "target": "es2023", "strict": true },
  "include": ["src"]
}
EOF

$ cat > src/index.ts <<'EOF'
/** Join path segments with a single slash. */
export function joinPath(...parts: string[]): string {
  return parts.join("/").replace(/\/+/g, "/")
}
EOF

$ tsc -p .

$ npm pack
npm notice
npm notice 📦  @acme/kit@1.3.0
npm notice Tarball Contents
npm notice 109B dist/index.d.ts
npm notice 135B dist/index.js
npm notice 194B package.json
npm notice Tarball Details
npm notice name: @acme/kit
npm notice version: 1.3.0
npm notice filename: acme-kit-1.3.0.tgz
npm notice package size: 388 B
npm notice unpacked size: 438 B
npm notice shasum: eb3924709c95f7b2d6c883c2cd5adfde3b860b2d
npm notice integrity: sha512-1d1oJfJotAu6Y[...]/dBeKSLjyB4hA==
npm notice total files: 3
npm notice
acme-kit-1.3.0.tgz

$ mkdir -p ~/lab/publishing-a-package/sc/consumer/src

$ cd ~/lab/publishing-a-package/sc/consumer

$ printf '{ "name": "downstream", "version": "1.0.0", "type": "module", "private": true }\n' > package.json

$ npm install --no-fund --no-audit ../kit/acme-kit-1.3.0.tgz

added 1 package in 99ms
```

`npm pack` prints the same report as the dry run in the lesson on preparing to publish, but this time it writes `acme-kit-1.3.0.tgz`, which the last line names. This kit has no README, so the tarball holds three files. The hashes differ from the earlier ones, because the `package.json` here is different.

`npm install` with a path to a `.tgz` installs that file as if it came from the registry. It adds `"@acme/kit": "file:../kit/acme-kit-1.3.0.tgz"` to the `dependencies` of the consumer and unpacks the tarball into `node_modules/@acme/kit`. Its last line counts the packages that it added and gives the time, which varies. `--no-fund` and `--no-audit` drop the funding and audit lines. Type-check and run the consumer as a user would.

```console runnable
$ cd ~/lab/publishing-a-package/sc/consumer

$ cat > src/use.ts <<'EOF'
import { joinPath } from "@acme/kit"

const url: string = joinPath("api", "v1", "users")
console.log(url)
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": { "module": "nodenext", "moduleResolution": "nodenext", "noEmit": true, "strict": true, "skipLibCheck": true },
  "include": ["src"]
}
EOF

$ tsc -p . && echo typechecks
typechecks

$ tsx src/use.ts
api/v1/users
```

The types of the installed package resolve, because `tsc` finds no errors and the `echo` runs. Its runtime works, because `tsx` prints the joined path. That is the whole smoke test, and it covers exactly what a consumer would hit.

```quiz
id: sup-why-smoke
question: "Why can the passing test suite of a package still ship broken types to consumers?"
options:
  - text: "The suite imports from `src` under the config of the package, while consumers import the emitted `.d.ts` through `exports` under their own config, because those are two different surfaces and the suite never touches the second"
    correct: true
  - "Test runners cannot type-check TypeScript, because they strip the types"
  - "Consumers always use a newer compiler than the author, because they install later"
  - "The `.d.ts` files are generated after the tests run, because declaration emit comes last"
explain: "Your tests type-check the source with your settings. The install path is different, because it goes through the emitted declarations, resolved through your `exports` map, under the `moduleResolution` of the consumer. A broken `exports` path or a missing `types` condition passes your suite and fails on install. A consumer smoke test, which packs, installs and type-checks, is what covers that path."
```

## A regression your own tests miss

Take a concrete case. Suppose that a change makes `joinPath` return `null` when it gets no parts, so its return type becomes `string | null`, and the author bumps to `1.3.1`. The tests of the package call `joinPath` with real parts and check the string that it returns, so they still pass, and the runtime behavior for a normal call is unchanged. The consumer assigns the result to a `string`, though, and now fails to type-check against the installed tarball.

```console
$ cd ~/lab/publishing-a-package/sc/kit

$ cat > src/index.ts <<'EOF'
/** Join path segments with a single slash, or null when there are none. */
export function joinPath(...parts: string[]): string | null {
  if (parts.length === 0) return null
  return parts.join("/").replace(/\/+/g, "/")
}
EOF

$ tsc -p .

$ npm version patch --no-git-tag-version
v1.3.1

$ npm pack --silent
acme-kit-1.3.1.tgz

$ cd ~/lab/publishing-a-package/sc/consumer

$ npm install --no-fund --no-audit ../kit/acme-kit-1.3.1.tgz

changed 1 package in 106ms

$ tsc -p .
src/use.ts(3,7): error TS2322: Type 'string | null' is not assignable to type 'string'.
  Type 'null' is not assignable to type 'string'.
```

The kit builds cleanly, `npm version` moves it to `1.3.1` and `npm pack --silent` writes the new tarball. Installing it reports `changed 1 package`, because `@acme/kit` was already there and only its version changed. Then `tsc` fails on line 3, column 7, which is `url` in `const url: string = ...`. TS2322 says that `string | null` does not fit `string`, and the indented line names the part that does not fit, `null`. `tsx src/use.ts` would still print `api/v1/users`, because the call passes three parts.

The tests of the author passed, and the consumer smoke test failed. That failure is the point. It caught, before publish, a change that would have broken every consumer who assigns the result of `joinPath` to a `string`. That is the kind of breaking type change that must be a major bump, and here it shows up as a failing build instead of a bug report.

## Make it a CI matrix

One consumer with one `tsconfig` is a good smoke test, and a few consumers with different configs are a safety net. Consumers do not all resolve the same way, so run the installed package through more than one. A practical CI job runs steps like these.

```sh
npm pack --silent
# install the tarball into each fixture project, then:
tsc -p fixtures/node16
tsc -p fixtures/bundler
npx @arethetypeswrong/cli --pack .
npx publint
```

Each fixture is a small consumer project like `consumer/` above, with its own `tsconfig.json`. One uses `node16` resolution and the other uses `bundler`. The tool from the lesson on shipping types correctly, `@arethetypeswrong/cli`, is the automated form of that matrix. `--pack .` packs the current folder, checks how your types resolve for every kind of consumer and deletes the tarball afterwards. Call it by its full package name, or install it as a dev dependency and call `npx attw`. A bare `npx attw` with nothing installed fetches the npm package named `attw`, which is only a placeholder that exists to block dependency confusion.

`publint` lints the publish configuration. Run it in the kit, and it packs the package and checks every path.

```console
$ npx publint
Running publint v0.3.25 for @acme/kit...
Packing files with `npm pack`...
Linting...
All good!
```

The first three lines name the version, here 0.3.25, and the steps that it takes. The version moves. `All good!` means that it found nothing. Point the `types` condition at a file that does not exist, such as `./dist/types.d.ts`, and it says so.

```text
Errors:
1. pkg.exports["."].types is ./dist/types.d.ts but the file does not exist.
```

It exits with `1`, which fails the job. The two tools cover different ground. `publint` checks that the configuration is consistent and the files exist. It says `All good!` for the `@lib/broken` package from the lesson on shipping types correctly, whose `exports` has no `types` condition and which ships no declarations at all. Nothing in that configuration points at a missing file, so `publint` has nothing to report. `attw` catches that package, even under `--profile esm-only`.

```text
❌ Import resolved to JavaScript files, but no type declarations were found. https://github.com/arethetypeswrong/arethetypeswrong.github.io/blob/main/docs/problems/UntypedResolution.md
```

Its table marks both `node16 (from ESM)` and `bundler` as `❌ No types`, and it exits with `1`. Run both tools, and "it worked when I tried it" becomes a check that runs on every release.

## Keep a real consumer in the repository

The most durable version of this check is a real example that imports the package by name. It can be an `examples/` app or an `e2e/` workspace that resolves `@acme/kit` the way a user does, not by a relative path into `src`. It type-checks and runs in CI against the built package, so a broken `exports` or a mismatched declaration fails the build on the pull request that introduced it. It also serves as documentation, because a consumer who wants to see the package used correctly has a working project to read.

```mistakes
- **Trusting a passing unit suite to mean that the package installs cleanly.** The suite tests `src`, while consumers test the emitted `.d.ts` through `exports`. Add a smoke test that packs and installs.
- **Importing the example by a relative path into `src`.** That resolves your source, not the published package, so it misses mistakes in `exports` and `types`. Import by package name, against the installed tarball.
- **Testing only your own `tsconfig`.** Consumers vary. Run the installed package under `node16` and `bundler`, and add `attw` and `publint`.
- **Running `npx attw` with nothing installed.** It fetches a placeholder package, not the tool. Use `npx @arethetypeswrong/cli`, or install the CLI as a dev dependency first.
- **Catching regressions only after a bug report.** The smoke test catches a breaking type change before publish. Wire it into CI, so that a bad release fails your build, not the build of a consumer.
- **Letting the example drift.** An example that no longer type-checks against the current build is worse than none. Run it in CI, so that it stays honest.
```

## Practice

```task
id: sup-pack-install-check
title: Smoke-test the published tarball
goal: |
  Work under `~/lab/publishing-a-package/smoke`.

  - In `kit/`, build a package, `@lib/calc`, that exports `add(a: number, b: number): number`, compiled to `dist` with declarations. Its `package.json` sets `"type": "module"`, has an `exports` map with a `types` condition and has `"files": ["dist"]`. Pack it to a `.tgz`.
  - In `consumer/`, install that tarball, add a `tsconfig.json` with `nodenext` resolution and `noEmit`, and write `src/use.ts`, which imports `add` and assigns `add(2, 3)` to a `number`.

  The consumer must type-check cleanly against the installed package.

  One check runs `tsc -p .` and `npm pack` in `kit/`, confirms that `lib-calc-1.0.0.tgz` exists and prints `packed`. The other installs that tarball into `consumer/`, runs `tsc -p .` there and prints `ok` when it finds no errors.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/smoke/kit/src /home/learner/lab/publishing-a-package/smoke/consumer/src
  printf '{ "name": "consumer", "version": "1.0.0", "type": "module", "private": true }\n' > /home/learner/lab/publishing-a-package/smoke/consumer/package.json
hints:
  - 'Build the kit first with `tsc -p .`, then run `npm pack` to produce `lib-calc-1.0.0.tgz`.'
  - 'Install it into the consumer with `npm install ../kit/lib-calc-1.0.0.tgz`.'
  - 'The consumer imports by name, with `import { add } from "@lib/calc"`.'
checks:
  - name: The kit builds and packs
    run: cd /home/learner/lab/publishing-a-package/smoke/kit && tsc -p . && npm pack >/dev/null 2>&1 && test -f lib-calc-1.0.0.tgz && echo packed
    expect: packed
  - name: The consumer type-checks against the installed tarball
    run: cd /home/learner/lab/publishing-a-package/smoke/consumer && npm install --no-fund --no-audit ../kit/lib-calc-1.0.0.tgz >/dev/null 2>&1 && tsc -p . && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/publishing-a-package/smoke/kit/src ~/lab/publishing-a-package/smoke/consumer/src
  cd ~/lab/publishing-a-package/smoke/kit
  cat > package.json <<'EOF'
  {
    "name": "@lib/calc",
    "version": "1.0.0",
    "type": "module",
    "exports": { ".": { "types": "./dist/index.d.ts", "import": "./dist/index.js" } },
    "files": ["dist"],
    "license": "MIT"
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": { "rootDir": "src", "outDir": "dist", "module": "nodenext", "moduleResolution": "nodenext", "declaration": true, "target": "es2023", "strict": true },
    "include": ["src"]
  }
  EOF
  printf 'export function add(a: number, b: number): number { return a + b }\n' > src/index.ts
  tsc -p .
  npm pack
  cd ~/lab/publishing-a-package/smoke/consumer
  cat > package.json <<'EOF'
  { "name": "consumer", "version": "1.0.0", "type": "module", "private": true }
  EOF
  npm install --no-fund --no-audit ../kit/lib-calc-1.0.0.tgz
  cat > tsconfig.json <<'EOF'
  { "compilerOptions": { "module": "nodenext", "moduleResolution": "nodenext", "noEmit": true, "strict": true, "skipLibCheck": true }, "include": ["src"] }
  EOF
  cat > src/use.ts <<'EOF'
  import { add } from "@lib/calc"
  const n: number = add(2, 3)
  console.log(n)
  EOF
  tsc -p . && echo ok
```

```task
id: sup-matrix
title: Type-check the installed package two ways
goal: |
  Continue in `~/lab/publishing-a-package/smoke` from the previous task, with `@lib/calc` packed and installed into `consumer/`. Prove that the types of the installed package resolve under two consumer configurations, `node16` and `bundler`. Both type-checks must pass against the same installed tarball.

  Each check writes its own `tsconfig.json` in `consumer/`. The first sets `module` and `moduleResolution` to `node16`, and the second sets them to `esnext` and `bundler`. Each then runs `tsc -p .` and prints `ok` when it finds no errors.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/smoke/consumer/src
hints:
  - 'The consumer sets `"type": "module"`, so `node16` resolution can import the package, which ships only ESM.'
  - 'For node16, set `"module": "node16"` and `"moduleResolution": "node16"`. For bundler, set `"module": "esnext"` and `"moduleResolution": "bundler"`.'
  - 'Keep `src/use.ts` the same, and change only the `tsconfig` between runs.'
checks:
  - name: The installed package resolves under node16
    run: cd /home/learner/lab/publishing-a-package/smoke/consumer && printf '{"compilerOptions":{"module":"node16","moduleResolution":"node16","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json && tsc -p . && echo ok
    expect: ok
  - name: The installed package resolves under bundler
    run: cd /home/learner/lab/publishing-a-package/smoke/consumer && printf '{"compilerOptions":{"module":"esnext","moduleResolution":"bundler","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/lab/publishing-a-package/smoke/consumer
  printf '{"compilerOptions":{"module":"node16","moduleResolution":"node16","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json
  tsc -p . && echo ok
  printf '{"compilerOptions":{"module":"esnext","moduleResolution":"bundler","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json
  tsc -p . && echo ok
```
