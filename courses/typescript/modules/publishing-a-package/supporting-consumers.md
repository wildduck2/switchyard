---
id: supporting-consumers
title: "Supporting consumers"
summary: "Your own tests type-check your source, but consumers type-check the emitted `.d.ts` reached through your `exports` map — a different surface that your repo's green tests never touch. This lesson closes that gap with a consumer smoke test: pack the real tarball, install it into a throwaway project, and type-check and run it exactly as a user would, then show a regression that the package's own tests pass straight through but the installed consumer catches — and turns that into a CI matrix."
minutes: 26
objectives:
  - "Explain why a package's own tests do not prove its installed types work"
  - "Pack the real tarball, install it into a consumer, and type-check it"
  - "Catch a types regression that the package's own tests miss"
  - "Run the consumer check across several `tsconfig` setups as a CI matrix"
  - "Keep a real example consumer in the repo as an ongoing guard"
sources:
  - title: "npm docs: npm-pack"
    url: https://docs.npmjs.com/cli/v10/commands/npm-pack
  - title: "npm docs: npm-install (installing a local tarball)"
    url: https://docs.npmjs.com/cli/v10/commands/npm-install
  - title: "TypeScript Handbook: Choosing compiler options (for libraries)"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
resources:
  - title: "are-the-types-wrong (CLI)"
    url: https://github.com/arethetypeswrong/arethetypeswrong.github.io
    kind: reference
    note: "A tool to add to the consumer check in CI: `attw --pack` audits how the tarball's types resolve across consumer environments, the automated form of the matrix in this lesson."
  - title: "publint"
    url: https://publint.dev/
    kind: docs
    note: "Lints a package's publish configuration — `exports`, `types`, file paths — and reports common mistakes before consumers hit them."
---

## Your green tests do not cover the install

When your test suite runs, it imports your package from `src` with your `tsconfig`. A consumer does something different: they install your tarball and import the **emitted `.d.ts`**, resolved through your `exports` map, under *their* `tsconfig`. That is a surface your own tests never exercise. A broken `exports` path, a missing `types` condition, a declaration that does not match the runtime — all of these pass your green suite and fail on install.

The fix is a **consumer smoke test**: build the exact tarball you would publish, install it into a throwaway project, and type-check and run it the way a user would. It is cheap, and it is the only test that sees what consumers see. ([[testing]] built your package's unit tests; this is the test that sits one layer out, on the published artifact.)

## Install the exact bytes

Pack the package to a `.tgz` — the identical tarball a publish would upload — then install that file into a fresh consumer:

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
acme-kit-1.3.0.tgz

$ mkdir -p ~/lab/publishing-a-package/sc/consumer/src

$ cd ~/lab/publishing-a-package/sc/consumer

$ printf '{ "name": "downstream", "version": "1.0.0", "type": "module", "private": true }\n' > package.json

$ npm install --no-fund --no-audit ../kit/acme-kit-1.3.0.tgz
added 1 package
```

The consumer now has `@acme/kit` in `node_modules`, unpacked from the exact tarball a publish would ship. Type-check and run it as a user would:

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

The installed package's types resolve (`tsc` is clean) and its runtime works (`tsx` prints the joined path). That is the whole smoke test, and it exercises exactly what a consumer would hit.

```quiz
id: sup-why-smoke
question: "Why can a package's own passing test suite still ship broken types to consumers?"
options:
  - text: "The suite imports from `src` under the package's own config; consumers import the emitted `.d.ts` through `exports` under their config — a different surface the suite never touches"
    correct: true
  - "Test runners cannot type-check TypeScript"
  - "Consumers always use a newer compiler than the package author"
  - "The `.d.ts` files are generated after the tests run, so tests never see them"
explain: "Your tests type-check source with your settings. The install path is different: the emitted declarations, resolved via your `exports` map, under the consumer's `moduleResolution`. A broken `exports` path or missing `types` condition passes your suite and fails on install. A consumer smoke test — pack, install, type-check — is what covers that path."
```

## A regression your own tests miss

Here is the gap made concrete. Suppose a change makes `joinPath` return `string | null`, and the package author bumps to `1.3.1`. The package's own tests — which call `joinPath` and check the string it returns — still pass; the runtime behaviour for a normal call is unchanged. But the consumer, whose code assigns the result to a `string`, now fails to type-check against the installed tarball:

```console
$ cd ~/lab/publishing-a-package/sc/consumer

$ npm install ../kit/acme-kit-1.3.1.tgz
added 1 package

$ tsc -p .
src/use.ts(2,7): error TS2322: Type 'string | null' is not assignable to type 'string'.
  Type 'null' is not assignable to type 'string'.
```

The package author's suite was green. The consumer smoke test is red. That red is the whole point: it caught, before publish, a change that would have broken every consumer who assigns `joinPath`'s result to a `string` — the kind of breaking type change that must be a major bump, surfaced here as a failing build instead of a bug report.

## Make it a CI matrix

One consumer with one `tsconfig` is a good smoke test; a few consumers with different configs is a safety net. Consumers do not all resolve the same way, so run the installed package through more than one. A pragmatic CI job:

```console
$ npm pack
$ # install the tarball into each fixture, then:
$ tsc -p fixtures/node16     # a node16 consumer
$ tsc -p fixtures/bundler    # a bundler consumer
$ npx attw --pack            # audit the tarball's type resolution
$ npx publint                # lint the publish config
```

`attw --pack` is the automated form of the resolution matrix this module ran against a local package earlier — it packs and checks how your types resolve across `node16`, `bundler` and the rest in one command. `publint` catches publish-config mistakes (`exports` paths that do not exist, a missing `types` condition) before a consumer does. Together they turn "it worked when I tried it" into a check that runs on every release.

## Keep a real consumer in the repo

The most durable version of this is a real example that imports the package by name — an `examples/` app or an `e2e/` workspace that resolves `@acme/kit` the way a user does, not by relative path into `src`. It type-checks and runs in CI against the built package, so a broken `exports` or a mismatched declaration fails the build on the PR that introduced it. It doubles as documentation: a consumer who wants to see the package used correctly has a working project to read.

```mistakes
- **Trusting a green unit suite to mean the package installs cleanly.** The suite tests `src`; consumers test the emitted `.d.ts` via `exports`. Add a pack-and-install smoke test.
- **Importing the example by relative path into `src`.** That resolves your source, not the published package, so it misses `exports`/`types` mistakes. Import by package name against the installed tarball.
- **Testing only your own `tsconfig`.** Consumers vary. Run the installed package under `node16` and `bundler`, and add `attw`/`publint`.
- **Catching regressions only after a bug report.** The smoke test catches a breaking type change before publish. Wire it into CI so a bad release fails the build, not a consumer's.
- **Letting the example drift.** An example that no longer type-checks against the current build is worse than none. Run it in CI so it stays honest.
```

## Practice

```task
id: sup-pack-install-check
title: Smoke-test the published tarball
goal: |
  Work under `~/lab/publishing-a-package/smoke`. Build a package `@lib/calc` in `kit/` (export `add(a: number, b: number): number`, compiled to `dist` with declarations, `type: module`, an `exports` map with a `types` condition, `files: ["dist"]`). Pack it to a `.tgz`. Then in `consumer/`, install that tarball and write `src/use.ts` that imports `add` and assigns `add(2, 3)` to a `number`. The consumer must type-check clean against the installed package.

  The checks build and pack the kit, install the tarball, and run the consumer's `tsc --noEmit`.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/smoke/kit/src /home/learner/lab/publishing-a-package/smoke/consumer/src
  printf '{ "name": "consumer", "version": "1.0.0", "type": "module", "private": true }\n' > /home/learner/lab/publishing-a-package/smoke/consumer/package.json
hints:
  - 'Build the kit first (`tsc -p .`), then `npm pack` to produce `lib-calc-1.0.0.tgz`.'
  - 'Install it into the consumer with `npm install ../kit/lib-calc-1.0.0.tgz`.'
  - 'The consumer imports by name: `import { add } from "@lib/calc"`.'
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
  Continue in `~/lab/publishing-a-package/smoke` from the previous task, with `@lib/calc` packed and installed into `consumer/`. Prove the installed package's types resolve under two consumer configurations: `node16` and `bundler`. Both type-checks must pass against the same installed tarball.

  The checks write each `tsconfig` and run the consumer's `tsc --noEmit`.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/smoke/consumer/src
hints:
  - 'The consumer is `type: module`, so `node16` resolution can import the ESM-only package.'
  - 'For node16: `"module": "node16", "moduleResolution": "node16"`. For bundler: `"module": "esnext", "moduleResolution": "bundler"`.'
  - 'Keep `src/use.ts` the same; only the `tsconfig` changes between runs.'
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
