---
id: extensions-and-specifiers
title: "Extensions and specifiers"
summary: "A module specifier under Node's ESM rules must carry a file extension — and the surprising part is which one: you import a `.ts` source with a `.js` extension, because the specifier names the file that will exist at runtime, not the one on disk. This lesson writes specifiers that satisfy the resolver, meets the `TS2835` and `TS5097` errors that police them, and turns on `allowImportingTsExtensions` to write the real `.ts` extension — the mode the native Node runtime now understands."
minutes: 26
objectives:
  - "Write a relative ESM import with the `.js` extension that resolves to a `.ts` source"
  - "Explain why the specifier names the output file, not the source file"
  - "Recognize `TS2835` for a missing extension and fix it"
  - "Recognize `TS5097` for a `.ts` extension, and enable `allowImportingTsExtensions`"
  - "Run a `.ts` file that imports a `.ts` specifier with the native Node runtime"
sources:
  - title: "TypeScript Handbook: Modules reference — file extensions"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#file-extension-substitution
  - title: "TypeScript: allowImportingTsExtensions"
    url: https://www.typescriptlang.org/tsconfig/#allowImportingTsExtensions
  - title: "Node.js: ESM — mandatory file extensions"
    url: https://nodejs.org/api/esm.html#mandatory-file-extensions
resources:
  - title: "TypeScript 5.0 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html
    kind: reference
    note: "Where `allowImportingTsExtensions` arrived, alongside the other bundler-era resolution flags. The reference for writing the real extension."
  - title: "Node.js: TypeScript support"
    url: https://nodejs.org/api/typescript.html
    kind: docs
    note: "How the native Node runtime runs a `.ts` file by stripping types, and what it accepts in a specifier — the runtime side of the last section."
---

## The extension names the output, not the source

The last lesson ended on a jarring suggestion: for a source file `util.ts`, Node ESM resolution wants you to import `"./util.js"`. Writing `.js` to reach a `.ts` file looks like a mistake, but it is the rule, and the reason is clean once you see it.

A module specifier is a runtime instruction. When your program finally runs, the file beside it will be `util.js` — the JavaScript the compiler emitted. The specifier has to name *that* file, the one that exists when the code executes. TypeScript does not rewrite your import strings during emit (it deliberately leaves them alone), so the string you write is the string Node sees. Therefore you write the output name, `./util.js`, and the compiler performs **extension substitution**: it looks for the `.ts` source that will produce that `.js`, and type-checks against it.

Watch it resolve. The `.js` specifier type-checks against the `.ts` source and the program runs:

```console runnable
$ mkdir -p ~/lab/module-resolution/ext

$ cd ~/lab/module-resolution/ext

$ cat > package.json <<'EOF'
{ "name": "ext-demo", "type": "module" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "noEmit": true
  }
}
EOF

$ cat > util.ts <<'EOF'
export const n = 1
EOF

$ cat > main.ts <<'EOF'
import { n } from "./util.js"
console.log(n)
EOF

$ tsc

$ echo "exit $?"
exit 0

$ tsx main.ts
1
```

The compiler is silent — it found `util.ts` behind the `./util.js` specifier — and `tsx` runs the program, printing `1`. The `.js` you wrote is the name the emitted module would carry; the `.ts` on disk is what gets type-checked. Leave the extension off entirely and you are back to the previous lesson's `TS2835`, which spells the fix out for you: *Did you mean './util.js'?*

```quiz
id: es-why-js
question: "Your source is `util.ts`. Under Node ESM resolution, which specifier imports it?"
options:
  - text: "`\"./util.js\"` — the specifier names the emitted file, which is what runs"
    correct: true
  - "`\"./util\"` — extensions are always optional"
  - "`\"./util.ts\"` — always use the real source extension"
  - "`\"./util.mjs\"` — ESM requires `.mjs`"
explain: "TypeScript does not rewrite import strings on emit, so a specifier must name the runtime file — the emitted `./util.js`. The compiler substitutes the extension to find and type-check the `./util.ts` source behind it."
```

## Writing the real extension: allowImportingTsExtensions

Naming the output file is correct for a build-and-run pipeline, but it reads oddly, and in a project that is only ever type-checked (never emitted) — or run by a tool that understands TypeScript directly — you might prefer to write the honest extension, `"./util.ts"`. Try it with no extra configuration and the compiler stops you:

```console runnable
$ cd ~/lab/module-resolution/ext

$ cat > main.ts <<'EOF'
import { n } from "./util.ts"
console.log(n)
EOF

$ tsc
main.ts(1,19): error TS5097: An import path can only end with a '.ts' extension when 'allowImportingTsExtensions' is enabled.
```

`TS5097` guards the `.ts` extension because, by default, emitting a `./util.ts` import would produce broken JavaScript — there is no `util.ts` at runtime. The flag that lifts the guard is `allowImportingTsExtensions`, and TypeScript only lets you turn it on when you are **not** emitting, so the broken output can never be produced. Add it alongside `noEmit`:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "allowImportingTsExtensions": true,
    "noEmit": true
  }
}
EOF

$ tsc

$ echo "exit $?"
exit 0

$ node main.ts
1
```

Now the `.ts` specifier type-checks, and — the payoff — plain `node main.ts` runs it. Recent Node runs a `.ts` file by stripping its types and executing the JavaScript underneath, and it resolves a `./util.ts` specifier natively. So the once-odd-looking `.ts` import is exactly what a type-check-only project checked by `tsc` and run by Node's own TypeScript support wants. Two correct answers, then, for the same import: `.js` when you emit and ship JavaScript, `.ts` when nothing is emitted and a TypeScript-aware runtime runs the source.

```quiz
id: es-allow-ts
question: "Why does `allowImportingTsExtensions` require `noEmit` (or `emitDeclarationOnly`)?"
options:
  - text: "A `.ts` specifier would emit to broken JavaScript, so it is only allowed when nothing is emitted"
    correct: true
  - "It makes type-checking faster"
  - "`.ts` imports are only valid in declaration files"
  - "Node cannot run `.ts` files under any circumstances"
explain: "Emitting a `./util.ts` import would leave a reference to a file that does not exist at runtime. The flag is gated behind no-emit so that the invalid output can never be produced; a TypeScript-aware runtime then resolves the `.ts` specifier."
```

## Directory and index resolution

Specifiers also resolve folders. Under the Node modes, importing a directory does **not** automatically find its `index.js` the way the old CommonJS algorithm did — an ESM import of a folder needs the folder's `package.json` to point at an entry, or you name the file directly. Under `bundler` (and classic CommonJS), a bare folder import still falls back to `index`. This is one more way the Node modes are stricter: they ask you to be explicit where a bundler guesses.

The rule to carry out of this lesson is a single sentence: a module specifier is written for the runtime, so under Node's ESM rules it is explicit — a real extension, `.js` for emitted output or `.ts` for a TypeScript-aware runtime, and a named file rather than a bare directory. The [[modules]] module covers the import and export syntax these specifiers carry.

```mistakes
- **Writing `./util` and expecting it to resolve under Node ESM.** It raises `TS2835`. Add the extension the runtime needs.
- **Writing `./util.ts` without `allowImportingTsExtensions`.** `TS5097`. Either switch to `./util.js`, or enable the flag (with `noEmit`).
- **Turning on `allowImportingTsExtensions` in an emitting build.** The compiler refuses it unless emit is off, because the `.ts` specifier would survive into broken output.
- **Assuming a folder import finds `index.ts`.** Under the Node modes it does not; name the file or declare the entry in the folder's `package.json`.
```

## Practice

```task
id: es-js-specifier
title: Import a .ts source with a .js specifier
goal: |
  Work in `~/lab/module-resolution/spec`. Make an ESM project (`package.json` with `"type": "module"`, a `nodenext` `tsconfig.json`). Create `math.ts` exporting `function double(x: number): number` returning `x * 2`, and `main.ts` that imports it with the `.js` specifier `import { double } from "./math.js"` and prints `double(21)`.

  It must type-check and print:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/spec
hints:
  - 'The specifier is `"./math.js"` even though the file is `math.ts`.'
  - 'Run it with `tsx main.ts`.'
  - 'Keep `moduleResolution` and `module` both `nodenext`.'
checks:
  - name: It type-checks cleanly
    run: 'cd /home/learner/lab/module-resolution/spec && tsc && echo clean'
    expect: clean
  - name: The .js specifier resolves to the .ts source and runs
    run: cd /home/learner/lab/module-resolution/spec && tsx main.ts
    expect: '42'
solution: |
  cd ~/lab/module-resolution/spec
  cat > package.json <<'EOF'
  { "name": "spec", "type": "module" }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "noEmit": true
    }
  }
  EOF
  cat > math.ts <<'EOF'
  export function double(x: number): number {
    return x * 2
  }
  EOF
  cat > main.ts <<'EOF'
  import { double } from "./math.js"
  console.log(double(21))
  EOF
  tsc && tsx main.ts
```

```task
id: es-ts-extension
title: Enable the real .ts extension
goal: |
  Still in `~/lab/module-resolution/spec`, prove the two states of the `.ts` extension. First, change `main.ts` to import `"./math.ts"` and confirm `tsc` reports `TS5097`. Then add `"allowImportingTsExtensions": true` to the `tsconfig.json` (it already has `noEmit`) and confirm `tsc` is clean.
setup: |
  mkdir -p /home/learner/lab/module-resolution/spec
hints:
  - 'Without the flag, a `.ts` specifier is `TS5097`.'
  - '`allowImportingTsExtensions` is only allowed with `noEmit` (or `emitDeclarationOnly`).'
  - 'Grep the first run for `TS5097`, then re-run after adding the flag.'
checks:
  - name: With the flag enabled the .ts specifier type-checks
    run: 'cd /home/learner/lab/module-resolution/spec && tsc && echo clean'
    expect: clean
  - name: The tsconfig enables allowImportingTsExtensions
    run: 'cd /home/learner/lab/module-resolution/spec && grep -q allowImportingTsExtensions tsconfig.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/module-resolution/spec
  cat > main.ts <<'EOF'
  import { double } from "./math.ts"
  console.log(double(21))
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "allowImportingTsExtensions": true,
      "noEmit": true
    }
  }
  EOF
  tsc && echo clean
```
