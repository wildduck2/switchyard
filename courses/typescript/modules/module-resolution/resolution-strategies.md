---
id: resolution-strategies
title: "Resolution strategies"
summary: "When you write `import { x } from \"./util\"`, the compiler has to turn that string into a file on disk, and the rule it follows is set by one option: `moduleResolution`. This lesson compares the two that matter today — `nodenext`, which follows Node's real ESM-and-CommonJS rules and demands file extensions, and `bundler`, which resolves the relaxed way a bundler does — builds the same import under each, and watches one succeed where the other reports `TS2835`."
minutes: 26
objectives:
  - "Explain what `moduleResolution` controls, and that it is separate from `module`"
  - "Describe the `nodenext`, `node16`, `bundler` and classic strategies and when each applies"
  - "See why `nodenext` under ESM rejects an extensionless relative import with `TS2835`"
  - "See the same import resolve cleanly under `bundler`"
  - "Pick the right strategy for a Node program versus app code going through a bundler"
sources:
  - title: "TypeScript Handbook: Module Resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#module-resolution
  - title: "TypeScript: moduleResolution reference"
    url: https://www.typescriptlang.org/tsconfig/#moduleResolution
  - title: "Node.js: Modules — Packages"
    url: https://nodejs.org/api/packages.html
resources:
  - title: "TypeScript Handbook: Choosing compiler options"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
    kind: docs
    note: "A decision guide for `module` and `moduleResolution` by what you are building — a Node app, a library, or app code behind a bundler. The practical companion to this lesson."
  - title: "TypeScript Handbook: Modules reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The exhaustive reference for every resolution mode and how each reads package.json, extensions and the exports field."
---

## The string is not the file

Every import names a module with a string — `"./util"`, `"node:fs"`, `"react"`. None of those is a path to a real file. The compiler has to take the string and find the file it means, checking extensions, folders, `package.json` fields and `node_modules`. That search is **module resolution**, and the rule it follows is set by a single compiler option, `moduleResolution`.

It is worth separating two options that sound alike. `module` controls the module syntax the compiler **emits** (and, under the Node modes, how it reads each file). `moduleResolution` controls how it **finds** an imported file. In modern setups you usually set `module` and let `moduleResolution` follow, but they answer different questions: one is about output, the other about lookup.

There are four strategies you will meet:

| `moduleResolution` | What it models |
|--------------------|----------------|
| `nodenext` | Node's current rules for ESM and CommonJS, extensions and the `exports` field |
| `node16` | The same rules, pinned to the Node 16 behaviour; nearly identical to `nodenext` |
| `bundler` | How a bundler resolves: reads `exports`, but needs no file extensions |
| `classic` | The original 2012 TypeScript algorithm — legacy, never choose it for new code |

`classic` predates `node_modules` resolution and exists only for old projects; ignore it. The real choice is between the Node modes (`nodenext`/`node16`) and `bundler`, and the difference shows up most sharply in one place: whether a relative import may leave off its file extension.

## nodenext follows Node, extensions and all

Set up a tiny ESM project and let `nodenext` resolve an extensionless import. The `"type": "module"` in `package.json` is what makes Node — and the compiler — treat these files as ES modules:

```console runnable
$ mkdir -p ~/lab/module-resolution/nodenext

$ cd ~/lab/module-resolution/nodenext

$ cat > package.json <<'EOF'
{ "name": "nn-demo", "type": "module" }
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
import { n } from "./util"
console.log(n)
EOF

$ tsc
main.ts(1,19): error TS2835: Relative import paths need explicit file extensions in ECMAScript imports when '--moduleResolution' is 'node16' or 'nodenext'. Did you mean './util.js'?
```

`tsc` with no file argument reads the `tsconfig.json` in the current directory, and it rejects the import. `TS2835` is Node's real rule showing through: in a true ES module, Node does **not** guess extensions — `import "./util"` would fail at runtime, so the compiler fails it at compile time. The suggestion `./util.js` is the one to follow, and the next lesson explains why a `.ts` source is imported with a `.js` extension.

One subtlety worth knowing: drop the `"type": "module"` and the same folder becomes CommonJS, where extensionless imports are legal — so `nodenext` is strict only for the files Node treats as ESM. The strictness is not TypeScript being fussy; it is TypeScript matching exactly what the runtime will do.

```quiz
id: rs-ts2835
question: "Under `moduleResolution: nodenext` in an ESM package, why does `import { n } from \"./util\"` raise `TS2835`?"
options:
  - text: "Node's ESM resolver requires an explicit file extension, so the compiler enforces it too"
    correct: true
  - "`nodenext` cannot resolve relative paths at all"
  - "The file must be named `util.mts`"
  - "`export const` cannot be imported by name"
explain: "`nodenext` models Node's real ESM rules. A native ES module import carries its extension, because Node does not probe for one at runtime; the compiler reports `TS2835` and suggests the `.js` form."
```

## bundler resolves the relaxed way

Now build the same thing under `bundler`. A bundler like esbuild or Vite happily resolves `./util` to `util.ts` without an extension, so the `bundler` strategy does the same:

```console runnable
$ mkdir -p ~/lab/module-resolution/bundler

$ cd ~/lab/module-resolution/bundler

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "esnext",
    "moduleResolution": "bundler",
    "noEmit": true
  }
}
EOF

$ cat > util.ts <<'EOF'
export const n = 1
EOF

$ cat > main.ts <<'EOF'
import { n } from "./util"
console.log(n)
EOF

$ tsc

$ echo "exit $?"
exit 0
```

Same source, no error. `bundler` reads a package's `exports` field like the Node modes do, but it drops the extension requirement, because the bundler that will actually process these files resolves extensions itself. There is no `package.json` with `"type": "module"` here and it does not matter — `bundler` is not emulating Node's runtime, it is emulating a build tool.

That is the whole trade. `nodenext` gives you code that runs in Node with no build step, at the cost of writing extensions. `bundler` lets you write the terser extensionless imports, on the understanding that a bundler stands between your source and the runtime.

## Which to choose

The decision follows what runs your code:

- **A Node application or a published library that targets Node** → `nodenext`. The output runs in Node directly, and the extension rules keep it honest.
- **App code that always goes through a bundler** (a Vite or Next.js front end) → `bundler`. The bundler owns resolution, so you get the relaxed rules.
- **An old project on `node` or `classic`** → migrate it; those modes do not understand the `exports` field and will mis-resolve modern packages.

`module` travels with the choice: `nodenext` pairs with `module: nodenext`, and `bundler` pairs with an ESM `module` like `esnext` or `preserve`. The handbook's guide, linked in the resources, maps every combination to a project type, and the [[building-and-bundling]] module picks up the bundler pipeline from here.

```mistakes
- **Confusing `module` with `moduleResolution`.** One sets the emitted syntax, the other the lookup algorithm. You can type-check with `bundler` resolution and still emit any module format.
- **Choosing `node` or `classic` for new code.** Neither reads the `exports` field, so a modern package whose entry point is declared only in `exports` resolves wrong or not at all. Use `nodenext` or `bundler`.
- **Expecting `bundler` output to run in Node unbuilt.** `bundler` assumes a build step. If you run its extensionless output directly in Node ESM, the imports fail.
- **Fighting `TS2835` by switching to `bundler` just to silence it.** If the code really runs in Node, the extension is required; add it rather than hiding the rule.
```

## Practice

```task
id: rs-build-both
title: Resolve one import two ways
goal: |
  Work in `~/lab/module-resolution/strat`. Create `greeter.ts` that exports `const hello = "hi"`, and `app.ts` that imports it extensionless with `import { hello } from "./greeter"` and prints it.

  First prove it FAILS under Node ESM resolution: a `tsconfig.json` with `module` and `moduleResolution` both `nodenext`, plus a `package.json` with `"type": "module"`. Running `tsc` must report `TS2835`.
setup: |
  mkdir -p /home/learner/lab/module-resolution/strat
hints:
  - 'The `package.json` needs `"type": "module"` so the files are ES modules.'
  - 'Run `tsc` with no arguments; it reads the local `tsconfig.json`.'
  - 'Capture the error text — grep for `TS2835`.'
checks:
  - name: The extensionless ESM import is rejected with TS2835
    run: 'cd /home/learner/lab/module-resolution/strat && tsc 2>&1 | grep -q TS2835 && echo ok'
    expect: ok
solution: |
  cd ~/lab/module-resolution/strat
  cat > package.json <<'EOF'
  { "name": "strat", "type": "module" }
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
  cat > greeter.ts <<'EOF'
  export const hello = "hi"
  EOF
  cat > app.ts <<'EOF'
  import { hello } from "./greeter"
  console.log(hello)
  EOF
  tsc
```

```task
id: rs-bundler-ok
title: The same import under bundler
goal: |
  Still in `~/lab/module-resolution/strat`, add a second project in a `bundler/` subfolder: copy the same `greeter.ts` and `app.ts` (the extensionless import unchanged), but give it a `tsconfig.json` with `module: esnext` and `moduleResolution: bundler`. Running `tsc` there must succeed with no errors.
setup: |
  mkdir -p /home/learner/lab/module-resolution/strat/bundler
hints:
  - 'No `package.json` type is needed — `bundler` does not emulate Node.'
  - 'A clean `tsc` prints nothing; confirm with `echo "exit $?"`.'
  - 'The import stays `./greeter` with no extension.'
checks:
  - name: The extensionless import resolves cleanly under bundler
    run: 'cd /home/learner/lab/module-resolution/strat/bundler && tsc && echo clean'
    expect: clean
solution: |
  cd ~/lab/module-resolution/strat/bundler
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "esnext",
      "moduleResolution": "bundler",
      "noEmit": true
    }
  }
  EOF
  cat > greeter.ts <<'EOF'
  export const hello = "hi"
  EOF
  cat > app.ts <<'EOF'
  import { hello } from "./greeter"
  console.log(hello)
  EOF
  tsc && echo clean
```
