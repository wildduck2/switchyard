---
id: resolution-strategies
title: "Resolution strategies"
summary: "When you write `import { x } from \"./util\"`, the compiler has to turn that string into a file on disk, and one option sets the rule that it follows, `moduleResolution`. This lesson compares the two strategies that matter today. `nodenext` follows the real Node rules for ESM and CommonJS and demands file extensions, and `bundler` resolves the relaxed way that a bundler does. It builds the same import under each and watches one succeed where the other reports `TS2835`."
minutes: 26
objectives:
  - "Explain what `moduleResolution` controls, and that it is separate from `module`"
  - "Describe the `nodenext`, `node16` and `bundler` strategies and when each one applies"
  - "Know that TypeScript 7 removed the `classic` and `node10` strategies"
  - "See why `nodenext` under ESM rejects a relative import with no extension, with `TS2835`"
  - "See the same import resolve cleanly under `bundler`"
  - "Pick the right strategy for a Node program versus app code that goes through a bundler"
sources:
  - title: "TypeScript Handbook: Module Resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/theory.html#module-resolution
  - title: "TSConfig Reference: moduleResolution"
    url: https://www.typescriptlang.org/tsconfig/#moduleResolution
  - title: "Node.js: Packages"
    url: https://nodejs.org/api/packages.html
resources:
  - title: "TypeScript Handbook: Choosing Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html
    kind: docs
    note: "A decision guide for `module` and `moduleResolution`, organized by what you are building, such as a Node app, a library or app code behind a bundler. It is the practical companion to this lesson."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The full reference for every resolution mode and how each one reads `package.json`, extensions and the `exports` field."
---

## The string is not the file

Every import names a module with a string, such as `"./util"`, `"node:fs"` or `"react"`. None of those is a path to a real file. The compiler has to take the string and find the file that it means, checking extensions, folders, `package.json` fields and `node_modules`. That search is *module resolution*, and a single compiler option, `moduleResolution`, sets the rule that it follows.

It is worth separating two options that sound alike. `module` controls the module syntax that the compiler emits, and under the Node modes it also decides how the compiler reads each file. `moduleResolution` controls how the compiler finds an imported file. Under the Node modes, setting `module` also sets `moduleResolution` to match, but the two answer different questions, one about output and the other about lookup.

TypeScript 7 has three strategies:

| `moduleResolution` | What it models |
|--------------------|----------------|
| `nodenext` | The current Node rules for ESM and CommonJS, extensions and the `exports` field |
| `node16` | The rules of Node 16, which could not `require` an ES module, otherwise close to `nodenext` |
| `bundler` | How a bundler resolves, reading `exports` but needing no file extensions |

Two older strategies are gone. `classic` was the original TypeScript algorithm from before `node_modules` resolution, and `node10`, also spelled `node`, modeled Node from before the `exports` field. Both now fail with `TS5108`, and the message reads `Option 'moduleResolution=Classic' has been removed. Please remove it from your configuration.`, or the same with `node10`. The real choice is between the Node modes and `bundler`, and the difference shows up most sharply in one place, whether a relative import may leave off its file extension.

## nodenext follows Node, extensions and all

Set up a small ESM project and let `nodenext` resolve an import with no extension. The `"type": "module"` in `package.json` makes Node and the compiler treat these files as ES modules:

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

The commands before `tsc` print nothing. `tsc` with no file argument reads the `tsconfig.json` in the current folder, and it rejects the import. The position `(1,19)` points at the string `"./util"`. `TS2835` is the real Node rule showing through. In a true ES module, Node does not guess extensions, so `import "./util"` would fail at runtime, and the compiler fails it at compile time instead. Follow the suggestion, `./util.js`, and the next lesson explains why a `.ts` source is imported with a `.js` extension.

Drop the `"type": "module"`, and the same folder becomes CommonJS, where imports with no extension are legal, so `nodenext` is strict only for the files that Node treats as ESM. The strictness is not TypeScript being fussy. It is TypeScript matching what the runtime will do.

```quiz
id: rs-ts2835
question: "Under `moduleResolution: nodenext` in an ESM package, why does `import { n } from \"./util\"` raise `TS2835`?"
options:
  - text: "The Node ESM resolver requires an explicit extension, because Node does not search for one at runtime"
    correct: true
  - "`nodenext` cannot resolve relative paths, because it reads only `node_modules`"
  - "The file must be named `util.mts`, because ESM sources need that extension"
  - "`export const` cannot be imported by name, because ESM needs a default export"
explain: "`nodenext` models the real ESM rules of Node. A native ES module import carries its extension, because Node does not probe for one at runtime. The compiler reports `TS2835` and suggests the `.js` form."
```

## bundler resolves the relaxed way

Now build the same thing under `bundler`. A bundler such as esbuild or Vite resolves `./util` to `util.ts` without an extension, and the `bundler` strategy does the same:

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

`tsc` prints nothing, and `echo` prints `exit 0`. The same source compiles with no error. `bundler` reads the `exports` field of a package the way the Node modes do, but it drops the extension requirement, because the bundler that processes these files resolves extensions itself. There is no `package.json` with `"type": "module"` here, and it does not matter, because `bundler` emulates a build tool, not the Node runtime.

That is the whole trade. `nodenext` gives you code that runs in Node with no build step, at the cost of writing extensions. `bundler` lets you write shorter imports with no extension, on the understanding that a bundler stands between your source and the runtime.

## Which to choose

The decision follows what runs your code:

- A Node application, or a published library that targets Node, uses `nodenext`. The output runs in Node directly, and the extension rules keep it honest.
- App code that always goes through a bundler, such as a Vite or Next.js front end, uses `bundler`. The bundler owns resolution, so you get the relaxed rules.
- An old project on `node` or `classic` has to move to one of those two. TypeScript 7 removed both modes, and they never understood the `exports` field, so they resolved modern packages wrong.

`module` travels with the choice. `nodenext` pairs with `module: nodenext`, and `bundler` pairs with an ESM `module` such as `esnext` or `preserve`. The handbook guide in the resources maps every combination to a project type, and [[building-and-bundling]] picks up the bundler pipeline from here.

```mistakes
- **Confusing `module` with `moduleResolution`.** One sets the emitted syntax, and the other sets the lookup algorithm. `bundler` resolution works with `module` set to `preserve`, `commonjs` or any ES module format, and only a Node mode in `module` makes it fail, with `TS5095`.
- **Keeping `node` or `classic` from an old config.** TypeScript 7 removed both, and the config fails with `TS5108`. Neither one read the `exports` field, so a modern package whose entry is declared only in `exports` resolved wrong or not at all. Use `nodenext` or `bundler`.
- **Expecting `bundler` output to run in Node without a build.** `bundler` assumes a build step. If you run its output, with imports that have no extension, directly in Node ESM, the imports fail.
- **Switching to `bundler` only to silence `TS2835`.** If the code runs in Node, the extension is required. Add it rather than hiding the rule.
```

## Practice

```task
id: rs-build-both
title: Resolve one import two ways
goal: |
  Work in `~/lab/module-resolution/strat`. Create a `greeter.ts` that exports `const hello = "hi"`, and an `app.ts` that imports it with no extension, as `import { hello } from "./greeter"`, and prints it.

  Prove that the import fails under Node ESM resolution. Write a `tsconfig.json` that sets both `module` and `moduleResolution` to `nodenext`, and a `package.json` with `"type": "module"`. One check runs `tsc` and looks for `TS2835` in its output.
setup: |
  mkdir -p /home/learner/lab/module-resolution/strat
hints:
  - 'The `package.json` needs `"type": "module"`, so that the files are ES modules.'
  - 'Run `tsc` with no arguments, so that it reads the local `tsconfig.json`.'
  - 'The error line starts with `app.ts(1,` and contains `TS2835`.'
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
  Work in `~/lab/module-resolution/strat/bundler`, a second project inside the first. Copy the same `greeter.ts` and `app.ts`, with the import still unchanged, and give the folder a `tsconfig.json` with `module: esnext` and `moduleResolution: bundler`.

  One check runs `tsc && echo clean` in that folder, which must print exactly:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/module-resolution/strat/bundler
hints:
  - 'No `type` field is needed, because `bundler` does not emulate Node.'
  - 'A clean `tsc` prints nothing, and `echo "exit $?"` then prints `exit 0`.'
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
