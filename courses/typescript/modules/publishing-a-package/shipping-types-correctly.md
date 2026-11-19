---
id: shipping-types-correctly
title: "Shipping types correctly"
summary: "A consumer who installs your package chooses their own `moduleResolution`, and your package has to hand each one a `.d.ts` that it can find. Otherwise they get `any` and a red squiggle through no fault of their own. This lesson type-checks a real consumer against a local package under `nodenext`, `node16` and `bundler`, and shows `TS7016`, the error you get when the types are not reachable. It notes that TypeScript 7 removed the old `node10` resolution, and runs `@arethetypeswrong/cli` to audit the published tarball for every kind of consumer at once."
minutes: 28
objectives:
  - "Explain why the types of your package must resolve under several `moduleResolution` modes"
  - "Type-check a consumer against a local package under `nodenext`, `node16` and `bundler`"
  - "Recognize `TS7016` as the compiler failing to find your declarations, and fix it"
  - "Know that TypeScript 7 removed the legacy `node10` resolution"
  - "Audit how the types in a tarball resolve with `@arethetypeswrong/cli`"
sources:
  - title: "TypeScript Handbook: Modules (Theory and resolution)"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html
  - title: "TSConfig reference: moduleResolution"
    url: https://www.typescriptlang.org/tsconfig/#moduleResolution
  - title: "are-the-types-wrong (project)"
    url: https://github.com/arethetypeswrong/arethetypeswrong.github.io
resources:
  - title: "TypeScript Handbook: Choosing compiler options (for libraries)"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
    kind: docs
    note: "The official guidance on which module and resolution settings a published library should build with, so that its types reach the widest set of consumers."
  - title: "TypeScript Handbook: declaration files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/introduction.html
    kind: reference
    note: "Background on the `.d.ts` files that a consumer resolves, which are the output that your `types` pointer and the `types` condition in `exports` must lead to."
---

## Your types resolve on another machine

When you compile your own package, you control every compiler option. When a consumer installs it, they control theirs, and the setting that decides whether they see your types is `moduleResolution`. A modern app uses `nodenext` or `bundler`, a library might use `node16` and an older project might use something else entirely. Each one walks your `package.json` differently to find the `.d.ts` for an import.

Shipping types correctly means that your package serves a declaration file to all of those resolvers. Get it right, and the import is fully typed everywhere. Get it wrong, and some consumers get `any`, or a hard error, on `import { thing } from "your-package"`, even though your own tests with your own config pass. This lesson builds a package once and type-checks a consumer against it under three different resolution modes. [[module-resolution]] covered how a single project resolves imports, and here the same machinery decides whether the types of an installed package are reachable.

## The resolution matrix

Build the package, make a consumer that imports it, link the two and type-check the consumer. Start with the setup and the modern default, `nodenext`.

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

The symbolic link stands in for `npm install`. It puts the package folder at `node_modules/@acme/kit`, where the resolver looks for it. The only output is `resolves`, from the `echo`, which runs only when `tsc` succeeds. So the consumer found `joinPath` and its `string` return type through the `types` condition in the `exports` map of the package.

The `package.json` of the consumer says `"type": "module"`, and that matters for the next step. Under `node16`, a package that ships only ESM can be imported only by a consumer that is itself ESM. Take the `"type"` field out, and `tsc` rejects the import.

```text
src/app.ts(1,26): error TS1479: The current file is a CommonJS module whose imports will produce 'require' calls; however, the referenced file is an ECMAScript module and cannot be imported with 'require'. Consider writing a dynamic 'import("@acme/kit")' call instead.
  To convert this file to an ECMAScript module, change its file extension to '.mts', or add the field `"type": "module"` to '/home/learner/lab/publishing-a-package/app/package.json'.
```

TS1479 points at the module name on line 1. Without `"type": "module"`, `app.ts` is CommonJS, so its import would compile to `require`, and `require` cannot load an ES module. The indented line gives the two fixes. With the field in place, as in the setup above, change only the resolver to `node16`, and check again.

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

Run it once more with `bundler` resolution, the mode that Vite, esbuild and other bundlers follow, which pairs with `module: esnext`.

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

Three resolvers give three clean type-checks. A package whose `exports` carries a `types` condition pointing at a real `.d.ts` satisfies every modern consumer, and that is the target.

```quiz
id: stc-why-matrix
question: "Why test the types of a package under more than one `moduleResolution`?"
options:
  - text: "A package can serve types to one resolver and fail another, because each consumer picks their own resolver, and each one walks `package.json` differently to find the `.d.ts`"
    correct: true
  - "Different resolvers produce different runtime behavior, because they compile the package again"
  - "TypeScript requires every package to declare which resolver it supports, because of the `exports` field"
  - "It is the only way to measure the install size of the package, because resolution reads every file"
explain: "Resolution happens on the machine of the consumer, with the settings of the consumer. `nodenext`, `node16` and `bundler` each read `exports`, `types` and the file layout differently, so a package that resolves under your config can still fail under theirs. Testing the matrix is how you catch that before they do."
```

## node10 is gone in TypeScript 7

Older setups used `moduleResolution: node`, later renamed `node10`, which is the classic Node algorithm for CommonJS from before the `exports` field existed. TypeScript 7 removed it. Take a consumer that still carries it in this `tsconfig.json`.

```json
{
  "compilerOptions": {
    "module": "commonjs",
    "moduleResolution": "node10",
    "noEmit": true
  }
}
```

That consumer gets a hard error.

```console
$ tsc -p .
tsconfig.json(4,25): error TS5108: Option 'moduleResolution=node10' has been removed. Please remove it from your configuration.
```

Line 4, column 25 is the value `"node10"` in the config, and TS5108 says that the option no longer exists. The old spelling, `"node"`, gives the same message, still naming `node10`, and `"classic"` is removed too, with the same code.

The practical result for you as a publisher is to target `node16`, `nodenext` and `bundler`, which all understand `exports`. Consumers who build with TypeScript 7 no longer run the legacy algorithm that ignored `exports`. Consumers still on TypeScript 5 can, which is why the audit tool later in this lesson still reports a `node10` row.

## When the compiler cannot find your declarations

The failure that you are guarding against has its own code, TS7016. Suppose that a package emits its declarations into a separate `types/` folder and ships them, but its `exports` map points only at the runtime JavaScript. There is no `types` condition, and no `.d.ts` sits beside the `.js`. The compiler resolves the import to a `.js` file, finds no declaration for it and falls back to `any`. Under `strict`, that is an error. The second practice task below sets up exactly this package, `@lib/broken`, and its consumer reports this.

```console
$ tsc -p .
src/app.ts(1,21): error TS7016: Could not find a declaration file for module '@lib/broken'. '/home/learner/lab/publishing-a-package/stc-fix/kit/dist/index.js' implicitly has an 'any' type.
  Try `npm i --save-dev @types/lib__broken` if it exists or add a new declaration (.d.ts) file containing `declare module '@lib/broken';`
```

The first line points at the module name in the import and gives the full path of the `.js` file that the import resolved to. That file was found, so the runtime would work, but nothing typed it. The indented line suggests two ways out for a consumer. One is a separate types package from DefinitelyTyped, named with the `@types/scope__name` convention, and the other is a declaration file of their own.

TS7016 from a package that you know ships types means that nothing points the compiler at them. The fix belongs to the publisher, and a package with `exports` has two ways to do it.

- Add a `types` condition to the `exports` entry, listed first, before `import` and `require`.
- Place the `.d.ts` beside the `.js`, with the same base name, so that the compiler finds it next to the file that `exports` names.

A top-level `types` field is not enough on its own. Once a package has `exports`, `node16`, `nodenext` and `bundler` read only `exports`, and they skip that field. Add `"types": "./types/index.d.ts"` to the top level of `@lib/broken`, and the consumer still gets TS7016, with a different second line.

```text
  There are types at '/home/learner/lab/publishing-a-package/stc-fix/kit/types/index.d.ts', but this result could not be resolved when respecting package.json "exports". The '@lib/broken' library may need to update its package.json or typings.
```

The compiler did find the declarations through the top-level field, but `exports` overrides it, so they do not count. The top-level field still helps a consumer on the legacy resolver, which ignores `exports`. [[the-project-layout]] covers those pointers. The rule here is to check that they resolve, which is exactly what the matrix above does.

## Audit the tarball with are-the-types-wrong

Running `tsc` by hand under three configs is the manual version of a tool built for this job, `@arethetypeswrong/cli`, whose command is `attw`. It unpacks your tarball and reports how your types resolve for every kind of consumer at once. Pack the kit, then point the tool at the `.tgz`.

```console
$ cd ~/lab/publishing-a-package/kit

$ npm pack --silent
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

$ echo $?
1
```

`npm pack --silent` writes the tarball and prints only its filename, without the report. `npx` downloads the tool the first time, after asking whether to install it. This output is from version 0.18.5, and the version moves.

The tool prints the package name and version, then one paragraph for each kind of problem, each with a link to a page that explains it. The table has one row for each kind of consumer and one column for each entry point, here only `"@acme/kit"`.

- `node10` is a consumer on the legacy resolver. It fails outright, because that algorithm ignores `exports`, and this package has no `main` or top-level `types` to fall back on.
- `node16 (from CJS)` is a CommonJS file under `node16`. It finds the package, but only through a dynamic `import()`, because `require` cannot load ESM.
- `node16 (from ESM)` is an ES module under `node16`. It is green, and it gets ESM.
- `bundler` is a consumer that a bundler resolves for. It is green.

`attw` exits with `1` whenever it reports a problem, which lets it fail a CI job.

Read it honestly. `@acme/kit` ships only ESM, with `type: module` and a single `import` condition. `attw` confirms that it is green for modern ESM consumers and bundlers, and it flags the real limits of that choice, which are the two red and yellow rows. Those are not bugs in the types. They are the cost of shipping only ESM, shown so that you can decide knowingly. If you need CommonJS consumers too, ship a dual package. Add a `require` condition pointing at a CommonJS build with its own `.d.cts`, and those rows turn green.

If shipping only ESM is the plan, say so with `--profile esm-only`.

```console
$ npx @arethetypeswrong/cli --profile esm-only acme-kit-1.3.0.tgz

@acme/kit v1.3.0

 (ignoring resolutions: 'node10', 'node16-cjs')

(ignored per resolution) 💀 Import failed to resolve to type declarations or JavaScript files. https://github.com/arethetypeswrong/arethetypeswrong.github.io/blob/main/docs/problems/NoResolution.md

(ignored per resolution) ⚠️ A require call resolved to an ESM JavaScript file, which is an error in Node and some bundlers. CommonJS consumers will need to use a dynamic import. https://github.com/arethetypeswrong/arethetypeswrong.github.io/blob/main/docs/problems/CJSResolvesToESM.md


┌───────────────────┬────────────────────────────────────────┐
│                   │ "@acme/kit"                            │
├───────────────────┼────────────────────────────────────────┤
│ node16 (from ESM) │ 🟢 (ESM)                               │
├───────────────────┼────────────────────────────────────────┤
│ bundler           │ 🟢                                     │
├───────────────────┼────────────────────────────────────────┤
│ node10            │ (ignored) 💀 Resolution failed         │
├───────────────────┼────────────────────────────────────────┤
│ node16 (from CJS) │ (ignored) ⚠️ ESM (dynamic import only) │
└───────────────────┴────────────────────────────────────────┘

$ echo $?
0
```

The profile names the two kinds of consumer that it ignores, marks their problems and rows as `(ignored)` and moves those rows to the bottom. The exit status is now `0`, so a CI job passes for a package that is meant to ship only ESM, and still fails if a modern consumer breaks. The `--pack .` flag runs `npm pack` for you and deletes the tarball afterwards.

`attw` bundles its own TypeScript to analyze the tarball, which is version 5.6.1-rc in 0.18.5, so its results do not depend on the compiler that you build with. That bundled TypeScript 5 is also why it can still test `node10`.

```mistakes
- **Testing types only with your own config.** You might use `bundler` while a consumer uses `node16`. Check the matrix, or run `attw`, instead of assuming that your one config speaks for everyone.
- **An `exports` map with no `types` condition.** The runtime resolves, but the declarations may not. Put a `types` condition first in each `exports` entry.
- **Carrying `moduleResolution: node10` or `node` into TypeScript 7.** It was removed, and the config fails with `TS5108`. Use `node16`, `nodenext` or `bundler`.
- **Reading the `attw` warnings for a package that ships only ESM as failures.** A red `node10` row and a yellow CommonJS row are the expected limits of shipping only ESM. Use `--profile esm-only` to say so, and ship a dual package only if you need those consumers.
- **Shipping `.d.ts` files into a folder that nothing maps to.** Declarations that the manifest never points at are invisible, and the consumer gets `TS7016`.
```

## Practice

```task
id: stc-resolve-two-ways
title: Types that resolve under node16 and bundler
goal: |
  Work under `~/lab/publishing-a-package/stc`.

  - In `kit/`, build a package, `@lib/greet`, whose `src/index.ts` exports `greet(name: string): string`, compiled to `dist` with declarations. Its `package.json` sets `"type": "module"` and has an `exports` map with a `types` condition.
  - In `app/`, make a consumer whose `src/app.ts` imports `greet`, and link the package into `node_modules/@lib/greet`.

  The `package.json` of the consumer, with `"type": "module"`, is already in place, because under `node16` a package that ships only ESM can be imported only by an ESM consumer.

  One check runs `tsc -p .` in `kit/`, confirms that `dist/index.d.ts` exists, and prints `built`. The other two each write a `tsconfig.json` for the consumer, one with `node16` resolution and one with `bundler` resolution, run `tsc -p .` in `app/` and print `ok` when it finds no errors.
setup: |
  mkdir -p /home/learner/lab/publishing-a-package/stc/kit/src /home/learner/lab/publishing-a-package/stc/app/src
  printf '{\n  "name": "app",\n  "private": true,\n  "type": "module"\n}\n' > /home/learner/lab/publishing-a-package/stc/app/package.json
hints:
  - 'Build the kit first, so that `dist/index.d.ts` exists for the consumer to resolve.'
  - 'Link it with `ln -sfn` into `node_modules/@lib/greet` inside `app/`.'
  - 'For bundler resolution, the consumer needs `"module": "esnext"` with `"moduleResolution": "bundler"`. For node16, set both `module` and `moduleResolution` to `node16`.'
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
  In `~/lab/publishing-a-package/stc-fix`, a package, `@lib/broken`, is already built in `kit/`. Its `declarationDir` puts its declarations in a separate `types/` folder, and it ships them. But its `exports` map names only the `import` condition, so there is no `.d.ts` beside the `.js` and no `types` condition, and the consumer in `app/` gets `TS7016`.

  Fix the package and leave the consumer as it is. Add a `types` condition to the `exports` entry, listed first, pointing at `./types/index.d.ts`.

  One check reads the `exports` entry of the package, and prints `true` when its first key is `types` and its value ends in `.d.ts`. The other runs `tsc -p .` in `app/`, and prints `ok` when it finds no errors.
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
  - 'The declaration is at `types/index.d.ts`, not beside the `.js`, so the convention cannot find it. Only a `types` condition can.'
  - 'Add `"types": "./types/index.d.ts"` as the first key of the `exports` `.` entry, before `import`.'
  - 'Run `tsc -p .` in `app/` again to confirm the fix.'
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
