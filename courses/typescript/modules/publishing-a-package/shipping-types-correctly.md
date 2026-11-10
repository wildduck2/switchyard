---
id: shipping-types-correctly
title: "Shipping types correctly"
summary: "A consumer who installs your package chooses their own `moduleResolution`, and your package has to hand each one a `.d.ts` it can find — or they get `any` and a red squiggle through no fault of their own. This lesson type-checks a real consumer against a local package under `nodenext`, `node16` and `bundler`, shows the error you get when the types are not reachable (`TS7016`), notes that TypeScript 7 removed the old `node10` resolution, and runs `@arethetypeswrong/cli` to audit the published tarball across every consumer at once."
minutes: 28
objectives:
  - "Explain why your package's types must resolve under several `moduleResolution` modes"
  - "Type-check a consumer against a local package under `nodenext`, `node16` and `bundler`"
  - "Recognise `TS7016` as 'the compiler could not find your declarations' and fix it"
  - "Know that TypeScript 7 removed the legacy `node10` resolution"
  - "Audit a tarball's type resolution with `@arethetypeswrong/cli`"
sources:
  - title: "TypeScript Handbook: Modules — Theory and resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
  - title: "TSConfig reference: moduleResolution"
    url: https://www.typescriptlang.org/tsconfig/#moduleResolution
  - title: "are-the-types-wrong (project)"
    url: https://github.com/arethetypeswrong/arethetypeswrong.github.io
resources:
  - title: "TypeScript Handbook: Choosing compiler options (for libraries)"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
    kind: docs
    note: "The official guidance on which module/resolution settings a published library should build with so its types reach the widest set of consumers."
  - title: "TypeScript Handbook: declaration files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
    kind: reference
    note: "Background on the `.d.ts` files a consumer resolves through — the output your `types` pointer and `exports` `types` condition must lead to."
---

## Your types are resolved on someone else's machine

When you compile your own package, you control every compiler option. When a consumer installs it, they control theirs — and the setting that decides whether they see your types is `moduleResolution`. A modern app uses `nodenext` or `bundler`; a library might use `node16`; an older project might use something else entirely. Each one walks your `package.json` differently to find the `.d.ts` for an import.

Shipping types correctly means your package serves a declaration file to **all** of those resolvers. Get it right and the import is fully typed everywhere. Get it wrong and some consumers — but maybe not you, testing with your own config — get `any`, or a hard error, on `import { thing } from "your-package"`. This lesson builds a package once and type-checks a consumer against it under three different resolution modes. ([[module-resolution]] covered how a single project resolves imports; here the same machinery decides whether an *installed* package's types are reachable.)

## The resolution matrix

Build the package, make a consumer that imports it, link the two, and type-check the consumer. First the setup and the modern default, `nodenext`:

```console runnable
$ mkdir -p ~/lab/publishing-a-package/kit/src ~/lab/publishing-a-package/app/src

$ cd ~/lab/publishing-a-package/kit

$ cat > package.json <<'EOF'
{
  "name": "@acme/kit",
  "version": "1.3.0",
  "type": "module",
  "exports": {
    ".": {
      "types": "./dist/index.d.ts",
      "import": "./dist/index.js"
    }
  },
  "files": ["dist"],
  "license": "MIT"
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

$ cat > src/index.ts <<'EOF'
/** Join path segments with a single slash. */
export function joinPath(...parts: string[]): string {
  return parts.join("/").replace(/\/+/g, "/")
}
EOF

$ tsc -p .

$ cd ~/lab/publishing-a-package/app

$ mkdir -p node_modules/@acme

$ ln -sfn ~/lab/publishing-a-package/kit node_modules/@acme/kit

$ cat > package.json <<'EOF'
{
  "name": "app",
  "private": true,
  "type": "module"
}
EOF

$ cat > src/app.ts <<'EOF'
import { joinPath } from "@acme/kit"

const url: string = joinPath("api", "v1", "users")
console.log(url)
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "noEmit": true,
    "strict": true,
    "skipLibCheck": true
  },
  "include": ["src"]
}
EOF

$ tsc -p . && echo resolves
resolves
```

`tsc` printed nothing but `resolves` — no errors, so the consumer found `joinPath` and its `string` return type through the package's `exports` `types` condition. The consumer's own `package.json` says `"type": "module"`, which matters for the next step: under `node16`, an ESM-only package can only be imported by a consumer that is itself ESM. Change only the resolver to `node16` and check again:

```console runnable
$ cd ~/lab/publishing-a-package/app

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "node16",
    "moduleResolution": "node16",
    "noEmit": true,
    "strict": true,
    "skipLibCheck": true
  },
  "include": ["src"]
}
EOF

$ tsc -p . && echo resolves
resolves
```

And once more with `bundler` resolution (the mode Vite, esbuild and friends emulate), which pairs with `module: esnext`:

```console runnable
$ cd ~/lab/publishing-a-package/app

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "noEmit": true,
    "strict": true,
    "skipLibCheck": true
  },
  "include": ["src"]
}
EOF

$ tsc -p . && echo resolves
resolves
```

Three resolvers, three clean type-checks. A package whose `exports` carries a `types` condition pointing at a real `.d.ts` satisfies every modern consumer. That is the target.

```quiz
id: stc-why-matrix
question: "Why test a package's types under more than one `moduleResolution`?"
options:
  - text: "A consumer picks their own resolver, and each one walks `package.json` differently to find the `.d.ts` — a package can serve types to one and fail another"
    correct: true
  - "Different resolvers produce different runtime behaviour"
  - "TypeScript requires every package to declare which resolver it supports"
  - "It is the only way to measure the package's install size"
explain: "Resolution happens on the consumer's machine with the consumer's settings. `nodenext`, `node16` and `bundler` each read `exports`, `types` and the file layout differently, so a package that resolves under your config can still fail under theirs. Testing the matrix is how you catch that before they do."
```

## node10 is gone in TypeScript 7

Older setups used `moduleResolution: node` (later renamed `node10`) — the classic Node CommonJS algorithm that predates the `exports` field. TypeScript 7 **removed** it. A consumer still carrying it in their config gets a hard error, and a package can no longer rely on that algorithm being available:

```console
$ cat tsconfig.json
{
  "compilerOptions": {
    "module": "commonjs",
    "moduleResolution": "node10",
    "noEmit": true
  }
}

$ tsc -p .
tsconfig.json(1,66): error TS5108: Option 'moduleResolution=node10' has been removed. Please remove it from your configuration.
```

The practical consequence for you as a publisher: target `node16`/`nodenext` and `bundler`, which all understand `exports`. The legacy algorithm that ignored `exports` is no longer something modern TypeScript consumers run.

## When the compiler cannot find your declarations: TS7016

The failure you are guarding against has a specific code. Suppose a package emits its declarations into a separate `types/` folder, ships them, but its `exports` map points only at the runtime JavaScript with no `types` condition and no `.d.ts` beside the `.js`. The compiler resolves the import to a `.js` file, finds no declaration for it, and falls back to `any` — under `strict` that is an error:

```console
$ tsc -p .
src/app.ts(1,23): error TS7016: Could not find a declaration file for module '@acme/kitbroken'. 'kitbroken/dist/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/acme__kitbroken` if it exists or add a new declaration (.d.ts) file containing `declare module '@acme/kitbroken';`
```

`TS7016` from a package you *know* ships types means one thing: nothing points the compiler at them. The fix is on the publisher's side — add a `types` condition to the `exports` entry (listed first, before `import`/`require`), set the top-level `types` field, or place the `.d.ts` as a sibling of the `.js` with the same base name so the convention finds it. [[the-project-layout]] covers those pointers; the rule here is to verify they actually resolve, which is exactly what the matrix above does.

## Audit the tarball with are-the-types-wrong

Running `tsc` by hand under three configs is the manual version of a tool built for exactly this: `@arethetypeswrong/cli` (`attw`). It unpacks your tarball and reports how your types resolve from every consumer environment at once. Point it at a packed `.tgz`:

```console
$ npm pack
acme-kit-1.3.0.tgz

$ npx @arethetypeswrong/cli acme-kit-1.3.0.tgz

@acme/kit v1.3.0

💀 Import failed to resolve to type declarations or JavaScript files. https://github.com/arethetypeswrong/arethetypeswrong.github.io/blob/main/docs/problems/NoResolution.md

⚠️ A require call resolved to an ESM JavaScript file, which is an error in Node and some bundlers. CommonJS consumers will need to use a dynamic import. https://github.com/arethetypeswrong/arethetypeswrong.github.io/blob/main/docs/problems/CJSResolvesToESM.md


┌───────────────────┬──────────────────────────────┐
│                   │ "@acme/kit"                  │
├───────────────────┼──────────────────────────────┤
│ node10            │ 💀 Resolution failed         │
├───────────────────┼──────────────────────────────┤
│ node16 (from CJS) │ ⚠️ ESM (dynamic import only) │
├───────────────────┼──────────────────────────────┤
│ node16 (from ESM) │ 🟢 (ESM)                     │
├───────────────────┼──────────────────────────────┤
│ bundler           │ 🟢                           │
└───────────────────┴──────────────────────────────┘
```

Read it honestly. `@acme/kit` is an **ESM-only** package (`type: module`, a single `import` condition). `attw` confirms it is 🟢 for modern ESM consumers and bundlers — and flags the real limits of that choice: a legacy `node10` resolver fails outright, and a CommonJS caller cannot `require()` it (they would need a dynamic `import()`). Those are not bugs in the types; they are the cost of shipping ESM-only, surfaced so you can decide knowingly. If you need CommonJS consumers too, you ship a dual package — add a `require` condition pointing at a CommonJS build with its own `.d.cts` — and `attw` turns those rows green. (`attw` bundles its own TypeScript to analyse the tarball, so its version is independent of the compiler you build with.)

```mistakes
- **Testing types only with your own config.** You might use `bundler`; a consumer uses `node16`. Check the matrix, or run `attw`, instead of assuming your one config speaks for all.
- **An `exports` map with no `types` condition.** The runtime resolves but the declarations may not. Put a `types` condition first in each `exports` entry.
- **Carrying `moduleResolution: node10` (or `node`) into TypeScript 7.** It was removed — `TS5108`. Use `node16`, `nodenext`, or `bundler`.
- **Reading an ESM-only package's `attw` warnings as failures.** 💀 on `node10` and ⚠️ on CommonJS `require` are the expected, honest limits of ESM-only. Ship a dual package only if you actually need those consumers.
- **Shipping `.d.ts` into a folder nothing maps to.** Declarations the manifest never points at are invisible — the consumer gets `TS7016`.
```

## Practice

```task
id: stc-resolve-two-ways
title: Types that resolve under node16 and bundler
goal: |
  Work under `~/lab/publishing-a-package/stc`. Build a package `@lib/greet` in `kit/` whose `src/index.ts` exports `greet(name: string): string`, compiled to `dist` with declarations, and whose `package.json` is `type: module` with an `exports` map carrying a `types` condition. Then make a consumer in `app/` that imports `greet` and links the package into `node_modules/@lib/greet`, and type-check it clean under **both** `node16` and `bundler` resolution.

  The consumer's `package.json` (`"type": "module"`) is already in place — an ESM-only package can only be imported under `node16` by an ESM consumer. The checks run the consumer's `tsc --noEmit` under each resolver; both must pass.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/stc/kit/src /home/learner/lab/publishing-a-package/stc/app/src
  printf '{\n  "name": "app",\n  "private": true,\n  "type": "module"\n}\n' > /home/learner/lab/publishing-a-package/stc/app/package.json
hints:
  - 'Build the kit first so `dist/index.d.ts` exists for the consumer to resolve.'
  - 'Link it with `ln -sfn` into the consumer''s `node_modules/@lib/greet`.'
  - 'For bundler resolution the consumer needs `"module": "esnext"` with `"moduleResolution": "bundler"`; for node16, pair `module` and `moduleResolution` as `node16`.'
checks:
  - name: The kit builds its declaration
    run: cd /home/learner/lab/publishing-a-package/stc/kit && tsc -p . && test -f dist/index.d.ts && echo built
    expect: built
  - name: The consumer resolves the types under node16
    run: cd /home/learner/lab/publishing-a-package/stc/app && printf '{"compilerOptions":{"module":"node16","moduleResolution":"node16","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json && tsc -p . && echo ok
    expect: ok
  - name: The consumer resolves the types under bundler
    run: cd /home/learner/lab/publishing-a-package/stc/app && printf '{"compilerOptions":{"module":"esnext","moduleResolution":"bundler","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/lab/publishing-a-package/stc/kit
  cat > package.json <<'EOF'
  {
    "name": "@lib/greet",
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
  cat > src/index.ts <<'EOF'
  export function greet(name: string): string {
    return "Hi, " + name
  }
  EOF
  tsc -p .
  cd ~/lab/publishing-a-package/stc/app
  mkdir -p node_modules/@lib
  ln -sfn ~/lab/publishing-a-package/stc/kit node_modules/@lib/greet
  cat > src/app.ts <<'EOF'
  import { greet } from "@lib/greet"
  const m: string = greet("world")
  console.log(m)
  EOF
  # the consumer's package.json already has "type": "module"; prove it under node16:
  printf '{"compilerOptions":{"module":"node16","moduleResolution":"node16","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json
  tsc -p . && echo ok
```

```task
id: stc-fix-ts7016
title: Fix a TS7016 by pointing at the declarations
goal: |
  In `~/lab/publishing-a-package/stc-fix`, a package `@lib/broken` is already built. Its declarations are emitted into a separate `types/` folder (via `declarationDir`), it ships them, but its `exports` map names only the `import` condition — so there is no `.d.ts` beside the `.js` and no `types` condition, and the consumer in `app/` gets `TS7016`. Fix the **package** so the consumer resolves the types: add a `types` condition (listed first) to the `exports` entry, pointing at `./types/index.d.ts`. Do not touch the consumer.

  The check runs the consumer's `tsc --noEmit`; after your fix it must pass.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/stc-fix/kit/src /home/learner/lab/publishing-a-package/stc-fix/app/src
  cd /home/learner/lab/publishing-a-package/stc-fix/kit
  cat > package.json <<'EOF'
  {
    "name": "@lib/broken",
    "version": "1.0.0",
    "type": "module",
    "exports": { ".": { "import": "./dist/index.js" } },
    "files": ["dist", "types"],
    "license": "MIT"
  }
  EOF
  printf '{"compilerOptions":{"rootDir":"src","outDir":"dist","declaration":true,"declarationDir":"types","module":"nodenext","moduleResolution":"nodenext","target":"es2023"},"include":["src"]}\n' > tsconfig.json
  printf 'export function add(a: number, b: number): number { return a + b }\n' > src/index.ts
  tsc -p . >/dev/null 2>&1
  cd /home/learner/lab/publishing-a-package/stc-fix/app
  printf '{\n  "name": "app",\n  "private": true,\n  "type": "module"\n}\n' > package.json
  mkdir -p node_modules/@lib
  ln -sfn /home/learner/lab/publishing-a-package/stc-fix/kit node_modules/@lib/broken
  printf 'import { add } from "@lib/broken"\nconst n: number = add(2, 3)\nconsole.log(n)\n' > src/app.ts
  printf '{"compilerOptions":{"module":"nodenext","moduleResolution":"nodenext","noEmit":true,"strict":true,"skipLibCheck":true},"include":["src"]}\n' > tsconfig.json
hints:
  - 'The declaration is at `types/index.d.ts`, not beside the `.js`, so the convention cannot find it — only a `types` condition can.'
  - 'Add `"types": "./types/index.d.ts"` as the first key of the `exports` `.` entry, before `import`.'
  - 'Re-run the consumer''s `tsc -p .` to confirm the fix.'
checks:
  - name: The exports entry lists a types condition first
    run: cd /home/learner/lab/publishing-a-package/stc-fix/kit && node -e "const e=require('./package.json').exports['.'];const k=Object.keys(e);console.log(k[0]==='types' && e.types.endsWith('.d.ts'))"
    expect: 'true'
  - name: The consumer now resolves the types
    run: cd /home/learner/lab/publishing-a-package/stc-fix/app && tsc -p . && echo ok
    expect: ok
solution: |
  cd ~/lab/publishing-a-package/stc-fix/kit
  cat > package.json <<'EOF'
  {
    "name": "@lib/broken",
    "version": "1.0.0",
    "type": "module",
    "exports": { ".": { "types": "./types/index.d.ts", "import": "./dist/index.js" } },
    "files": ["dist", "types"],
    "license": "MIT"
  }
  EOF
  cd ~/lab/publishing-a-package/stc-fix/app
  tsc -p . && echo ok
```
