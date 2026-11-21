---
id: extensions-and-specifiers
title: "Extensions and specifiers"
summary: "A module specifier under the Node ESM rules must carry a file extension, and the surprising part is which one. You import a `.ts` source with a `.js` extension, because the specifier names the file that will exist at runtime, not the one on disk. This lesson writes specifiers that satisfy the resolver and meets the `TS2835` and `TS5097` errors that police them. Then it turns on `allowImportingTsExtensions` to write the real `.ts` extension, which Node can now run directly."
minutes: 26
objectives:
  - "Write a relative ESM import with the `.js` extension that resolves to a `.ts` source"
  - "Explain why the specifier names the output file, not the source file"
  - "Recognize `TS2835` for a missing extension and fix it"
  - "Recognize `TS5097` for a `.ts` extension, and enable `allowImportingTsExtensions`"
  - "Know that `rewriteRelativeImportExtensions` lets an emitting build use `.ts` specifiers"
  - "Run a `.ts` file that imports a `.ts` specifier with Node directly"
sources:
  - title: "TypeScript Handbook: File extension substitution"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#file-extension-substitution
  - title: "TSConfig Reference: allowImportingTsExtensions"
    url: https://www.typescriptlang.org/tsconfig/#allowImportingTsExtensions
  - title: "TSConfig Reference: rewriteRelativeImportExtensions"
    url: https://www.typescriptlang.org/tsconfig/#rewriteRelativeImportExtensions
  - title: "Node.js: Mandatory file extensions"
    url: https://nodejs.org/api/esm.html#mandatory-file-extensions
resources:
  - title: "TypeScript 5.0 Release Notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html
    kind: reference
    note: "The release that added `allowImportingTsExtensions`, together with the other resolution flags from the bundler era. It is the reference for writing the real extension."
  - title: "Node.js: TypeScript"
    url: https://nodejs.org/api/typescript.html
    kind: docs
    note: "How Node runs a `.ts` file by stripping its types, and what it accepts in a specifier. It is the runtime side of the section on the real `.ts` extension."
---

## The extension names the output, not the source

The last lesson ended on a strange suggestion. For a source file `util.ts`, Node ESM resolution wants you to import `"./util.js"`. Writing `.js` to reach a `.ts` file looks like a mistake, but it is the rule, and the reason is clear once you see it.

A module specifier is a runtime instruction. When your program runs, the file beside it will be `util.js`, the JavaScript that the compiler emitted. The specifier has to name that file, the one that exists when the code executes. By default, TypeScript leaves your import strings alone during emit, so the string that you write is the string that Node sees. So you write the output name, `./util.js`, and the compiler performs *extension substitution*. It looks for the `.ts` source that will produce that `.js` and type-checks against it.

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

The commands before `tsc` print nothing. `tsc` is silent too, because it found `util.ts` behind the `./util.js` specifier, and `echo` prints `exit 0`. `tsx` runs the program, which prints `1`, the value of `n`. The `.js` that you wrote is the name that the emitted module would carry, and the `.ts` on disk is what gets type-checked. Leave the extension off, and you are back to `TS2835` from the last lesson, which spells out the fix, `Did you mean './util.js'?`.

```quiz
id: es-why-js
question: "Your source is `util.ts`. Under Node ESM resolution, which specifier imports it?"
options:
  - text: "`\"./util.js\"`, because the specifier names the emitted file, which is what runs"
    correct: true
  - "`\"./util\"`, because extensions are always optional"
  - "`\"./util.ts\"`, because you always use the real source extension"
  - "`\"./util.mjs\"`, because ESM requires `.mjs`"
explain: "By default, TypeScript does not rewrite import strings on emit, so a specifier must name the runtime file, the emitted `./util.js`. The compiler substitutes the extension to find and type-check the `./util.ts` source behind it."
```

## Writing the real extension with allowImportingTsExtensions

Naming the output file is correct for a pipeline that builds and then runs, but it reads oddly. In a project that is only type-checked and never emitted, or run by a tool that understands TypeScript directly, you might prefer to write the honest extension, `"./util.ts"`. Try it with no extra configuration, and the compiler stops you:

```console runnable
$ cd ~/lab/module-resolution/ext

$ cat > main.ts <<'EOF'
import { n } from "./util.ts"
console.log(n)
EOF

$ tsc
main.ts(1,19): error TS5097: An import path can only end with a '.ts' extension when 'allowImportingTsExtensions' is enabled.
```

The `cat` command prints nothing. The position `(1,19)` points at the string `"./util.ts"`. `TS5097` guards the `.ts` extension, because by default, emitting a `./util.ts` import would produce broken JavaScript, since there is no `util.ts` at runtime. The flag that lifts the guard is `allowImportingTsExtensions`. TypeScript lets you turn it on only when the emit cannot produce that broken output, which means that `noEmit` or `emitDeclarationOnly` is set, or that `rewriteRelativeImportExtensions` rewrites the imports. Without one of those, the config fails with `TS5096`. Add the flag alongside `noEmit`:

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

`tsc` prints nothing, and `echo` prints `exit 0`. Now the `.ts` specifier type-checks, and plain `node main.ts` runs it and prints `1`. Node 24 runs a `.ts` file by stripping its types and executing the JavaScript underneath, and it resolves a `./util.ts` specifier natively. So the `.ts` import that looked odd is what a project wants when `tsc` only checks it and Node runs the source with its own TypeScript support.

A project that writes `.ts` specifiers can still emit JavaScript. `rewriteRelativeImportExtensions` tells the compiler to rewrite a relative `./util.ts` into `./util.js` in the output, and it permits the `.ts` specifiers on its own, without `allowImportingTsExtensions`:

```console runnable
$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "rewriteRelativeImportExtensions": true,
    "outDir": "dist"
  }
}
EOF

$ tsc

$ cat dist/main.js
import { n } from "./util.js";
console.log(n);

$ node dist/main.js
1
```

`tsc` prints nothing and writes `dist/main.js` and `dist/util.js`. The emitted import names `./util.js`, the file that now sits beside it, so `node dist/main.js` prints `1`. The source still says `./util.ts`. The rewrite applies only to relative specifiers, so a package name or an alias from `paths` is left as written.

That gives three correct ways to write the same import. Write `.js` when you emit and ship JavaScript. Write `.ts` with `allowImportingTsExtensions` when nothing is emitted and Node runs the source. Write `.ts` with `rewriteRelativeImportExtensions` when you want the source extension and still emit JavaScript.

```quiz
id: es-allow-ts
question: "Why does `allowImportingTsExtensions` require `noEmit`, `emitDeclarationOnly` or `rewriteRelativeImportExtensions`?"
options:
  - text: "A `.ts` specifier left in emitted JavaScript would point at a file that does not exist, because only `.js` files ship"
    correct: true
  - "Speed, because the flag makes type-checking faster"
  - "Declaration files, because `.ts` imports are valid only in a `.d.ts`"
  - "Node, because it cannot run `.ts` files at all"
explain: "Emitting a `./util.ts` import unchanged would leave a reference to a file that does not exist at runtime. So the flag needs a setting under which that output never appears. Either nothing is emitted, only declarations are emitted, or the compiler rewrites the extension to `.js`. Without one of them, the compiler reports `TS5096`."
```

## Folder and index resolution

Specifiers can also name folders. Under the Node modes, an ESM import of a folder does not find its `index.js` the way the old CommonJS algorithm did. Node refuses folder imports in ES modules with `ERR_UNSUPPORTED_DIR_IMPORT`, even when the folder has a `package.json` with a `main` field, and the compiler matches it. With a `lib/index.ts` beside it, `import { k } from "./lib"` fails with `TS2834: Relative import paths need explicit file extensions in ECMAScript imports when '--moduleResolution' is 'node16' or 'nodenext'. Consider adding an extension to the import path.` Unlike `TS2835`, this error suggests no file. Name the file yourself, as `./lib/index.js`. Under `bundler`, and in CommonJS files, a bare folder import still falls back to `index`. This is one more way that the Node modes are stricter. They ask you to be explicit where a bundler guesses.

The rule to take from this lesson is that a module specifier is written for the runtime. Under the Node ESM rules, it is explicit. It carries a real extension, `.js` for emitted output or `.ts` for Node running the source, and it names a file rather than a bare folder. [[modules]] covers the import and export syntax that these specifiers carry.

```mistakes
- **Writing `./util` and expecting it to resolve under Node ESM.** It raises `TS2835`. Add the extension that the runtime needs.
- **Writing `./util.ts` without `allowImportingTsExtensions`.** It raises `TS5097`. Switch to `./util.js`, enable the flag together with `noEmit`, or set `rewriteRelativeImportExtensions`.
- **Turning on `allowImportingTsExtensions` in a build that emits.** The compiler refuses it with `TS5096`, because the `.ts` specifier would survive into broken output. Turn emit off, emit only declarations, or let `rewriteRelativeImportExtensions` fix the specifiers.
- **Assuming that a folder import finds `index.ts`.** Under the Node modes, an ES module cannot import a folder, even one with its own `package.json`. Name the file, as in `./lib/index.js`.
```

## Practice

```task
id: es-js-specifier
title: Import a .ts source with a .js specifier
goal: |
  Work in `~/lab/module-resolution/spec`. Make an ESM project, with a `package.json` that has `"type": "module"` and a `tsconfig.json` that uses `nodenext`. Create a `math.ts` that exports `function double(x: number): number`, which returns `x * 2`. Then create a `main.ts` that imports it with the `.js` specifier, as `import { double } from "./math.js"`, and prints `double(21)`.

  One check runs `tsc && echo clean`, which must print `clean`. Another runs `tsx main.ts`, which must print exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/spec
hints:
  - 'The specifier is `"./math.js"` even though the file is `math.ts`.'
  - 'Run it with `tsx main.ts`.'
  - 'Set both `module` and `moduleResolution` to `nodenext`.'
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
  Work in `~/lab/module-resolution/spec`, which still holds the project from the last task. Prove the two states of the `.ts` extension. First, change `main.ts` to import `"./math.ts"`, and confirm that `tsc` reports `TS5097`. Then add `"allowImportingTsExtensions": true` to the `tsconfig.json`, which already has `noEmit`, and confirm that `tsc` is clean.

  One check runs `tsc && echo clean`, which must print exactly:

  ```
  clean
  ```

  Another looks for `allowImportingTsExtensions` in `tsconfig.json`.
setup: |
  mkdir -p /home/learner/lab/module-resolution/spec
hints:
  - 'Without the flag, a `.ts` specifier raises `TS5097`.'
  - '`allowImportingTsExtensions` needs `noEmit`, `emitDeclarationOnly` or `rewriteRelativeImportExtensions`, and this config already has `noEmit`.'
  - 'Search the first run for `TS5097` with `grep`, then run `tsc` again after adding the flag.'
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
