---
id: tsc-as-a-build
title: "tsc as a build"
summary: "The same `tsc` that reports type errors is also a build tool: it type-checks and then emits JavaScript, and in TypeScript 7 it is a native compiler that does both far faster than the old one. This lesson pins down what `tsc` produces — one `.js` per source file, with your `import` lines left in place, because `tsc` does not bundle — and the three switches that decide whether it emits at all: `--noEmit` for a type-check-only pass, the default that emits even when the types are wrong, and `noEmitOnError` to stop a broken build from writing files."
minutes: 24
objectives:
  - "Use `tsc` as both the type-checker and the emitter"
  - "See that `tsc` emits one file per module and never bundles"
  - "Run a type-check-only pass with `--noEmit`"
  - "Know that the default emits even when type-checking fails"
  - "Block emit on a type error with `noEmitOnError`"
sources:
  - title: "TypeScript Handbook: The TypeScript Compiler"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
  - title: "TSConfig reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
  - title: "TSConfig reference: noEmitOnError"
    url: https://www.typescriptlang.org/tsconfig/#noEmitOnError
resources:
  - title: "TypeScript 7 announcement: a native compiler"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
    kind: article
    note: "Why the TypeScript 7 `tsc` is a ground-up native port rather than the old JavaScript-based compiler, and what gets faster. The headline for this module's build-performance lesson and for the native-compiler-and-migration module."
  - title: "TSConfig reference: outDir"
    url: https://www.typescriptlang.org/tsconfig/#outDir
    kind: reference
    note: "The option that sends emitted files to a build folder, used here and set up fully in the project-layout module."
---

## The compiler is the build

Every other module has run `tsc` to find type errors. That same command is the build step: `tsc` type-checks your code and then **emits** JavaScript from it — erasing the types, downleveling newer syntax to the `target` you ask for, and writing a `.js` file for each source file. Checking and emitting are one pass of one tool. There is no separate "compile" program; the type-checker and the emitter are the same binary.

In TypeScript 7 that binary is a **native** compiler — a ground-up port that is no longer written in JavaScript — so both the checking and the emitting are far faster than in earlier versions. The command-line interface is unchanged: `tsc` is still `tsc`. What that native compiler means for large builds is the subject of [[the-native-compiler-and-migration]].

```console runnable
$ tsc --version
Version 7.0.2
```

## One file in, one file out

The first thing to understand about `tsc` as a build tool is what it does *not* do: it does not bundle. It compiles each source file to its own output file and leaves the `import` and `export` statements that tie them together exactly where they are. A two-file project becomes a two-file build, still linked by the same imports.

Build a tiny package of two modules — an entry point that imports a helper — and read what comes out:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/perfile/src

$ cd ~/lab/building-and-bundling/perfile

$ cat > package.json <<'EOF'
{ "name": "slugkit", "version": "1.0.0", "type": "module" }
EOF

$ cat > src/slug.ts <<'EOF'
export function slugify(title: string): string {
  return title.toLowerCase().replace(/\s+/g, "-")
}
EOF

$ cat > src/index.ts <<'EOF'
import { slugify } from "./slug.js"
console.log(slugify("Hello World"))
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "rootDir": "src",
    "outDir": "dist",
    "module": "nodenext",
    "target": "es2022"
  },
  "include": ["src"]
}
EOF

$ tsc -p .

$ ls dist
index.js
slug.js
```

Two source files, two output files. Now look at the entry point's output:

```console runnable
$ cat dist/index.js
import { slugify } from "./slug.js";
console.log(slugify("Hello World"));
```

The `import { slugify } from "./slug.js"` is still there. `tsc` compiled `index.ts` on its own, emitted `slug.ts` on its own, and left the link between them for the JavaScript runtime to resolve at load time. That is why the build is runnable directly by Node, which follows the import to `slug.js`:

```console runnable
$ node dist/index.js
hello-world
```

For a Node package this is exactly what you want — ship the files, let Node resolve the imports. But for a browser, or a single-file CLI, shipping a web of linked files is a problem, and that is the job a bundler does. [[the-project-layout]] set up this `src`-to-`dist` split; the next lesson picks up where `tsc` stops and bundles these files into one.

```quiz
id: tab-no-bundle
question: "You compile a two-file project with `tsc`. What does `dist` contain?"
options:
  - text: "Two files — one per source file — with the `import` between them left in place; `tsc` does not bundle"
    correct: true
  - "One bundled file with both modules concatenated"
  - "One file, because `tsc` always tree-shakes to a single entry"
  - "Two files with all imports removed and inlined"
explain: "`tsc` compiles each source file to its own output file and leaves the import/export statements untouched. Combining them into one file is bundling, which `tsc` does not do — that is a bundler's job."
```

## A pass that only checks: --noEmit

Sometimes you want the checking without the output. In continuous integration you run `tsc` purely to fail the build when the types are wrong; the actual JavaScript may be produced by a bundler, or not needed at all. `--noEmit` runs the full type-check and writes nothing:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/noemit

$ cd ~/lab/building-and-bundling/noemit

$ cat > app.ts <<'EOF'
const greeting: string = "hi"
console.log(greeting.toUpperCase())
EOF

$ tsc --noEmit app.ts

$ echo "exit $?"
exit 0
```

```console runnable
$ ls
app.ts
```

The directory still holds only `app.ts` — no `app.js` was written. `tsc` checked the file and exited `0` because the types are sound. This is the command a project runs in CI as its type-check gate, separate from whatever produces the shippable code.

## The default emits anyway — and how to stop it

Here is a surprise that catches people out: by default, `tsc` emits JavaScript **even when type-checking fails**. A type error is reported, the exit code is non-zero, but the `.js` file is still written. The reasoning is that a type error should not stop you from running the code while you iterate — but in a build pipeline it is usually the wrong default, because a broken build should produce nothing.

See it happen. This file has a clear type error:

```console runnable
$ mkdir -p ~/lab/building-and-bundling/onerror

$ cd ~/lab/building-and-bundling/onerror

$ cat > bad.ts <<'EOF'
const n: number = "not a number"
console.log(n)
EOF

$ tsc bad.ts
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.

$ echo "exit $?"
exit 2
```

```console runnable
$ ls
bad.js
bad.ts
```

The compiler reported `TS2322` and exited non-zero — yet `bad.js` is sitting there, emitted from code that does not type-check. To make the error actually stop the build, turn on `noEmitOnError`. Now the same error prevents any file from being written:

```console runnable
$ rm bad.js

$ tsc --noEmitOnError bad.ts
bad.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.

$ echo "exit $?"
exit 1
```

```console runnable
$ ls
bad.ts
```

Same error, but this time no `bad.js` — `noEmitOnError` held the emit back because the check failed. A real `tsconfig.json` for a package you ship almost always sets `"noEmitOnError": true` so that a failed type-check cannot leave half-built, wrong JavaScript in `dist`. [[tsconfig-in-depth]] covers where this sits among the other emit options.

```quiz
id: tab-noemitonerror
question: "With the default settings, `tsc` reports a type error and exits non-zero. What is in the output folder?"
options:
  - text: "The emitted `.js` file — the default emits even on a type error; `noEmitOnError` is what suppresses it"
    correct: true
  - "Nothing, because a type error always blocks emit"
  - "Nothing, because a non-zero exit code deletes the output"
  - "Only a `.d.ts` file, never the `.js`"
explain: "By default `tsc` emits JavaScript even when type-checking fails, so the `.js` is written despite the error. Setting `noEmitOnError: true` makes a failed check stop the emit, which is what a shipping build wants."
```

```mistakes
- **Expecting `tsc` to bundle.** It emits one file per module and keeps every import. If you need a single file for a browser or a CLI, reach for a bundler, not a compiler flag.
- **Trusting a build because the files appeared.** The default emits even on a type error. A `dist` folder full of files does not mean the types were sound — check the exit code, or set `noEmitOnError`.
- **Running a CI type-check without `--noEmit`.** A plain `tsc` in CI scatters `.js` files next to your source. Use `--noEmit` when you only want the check.
- **Confusing a non-zero exit with no output.** Exit `2` from `tsc` reports errors *and* may still have emitted. The exit code and the emit are two separate decisions.
```

## Practice

```task
id: tab-noemit-gate
title: A type-check-only gate
goal: |
  Work in `~/lab/building-and-bundling/gate`. Write `calc.ts` that declares `const base: number = 10` and logs `base * 2`. Run a type-check-only pass with `tsc --noEmit calc.ts` and confirm it both passes and writes no `.js`.

  Make the final confirmation print:

  ```
  checked-no-output
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/gate
hints:
  - 'Annotate `base` as `number` so the file type-checks cleanly.'
  - 'Run `tsc --noEmit calc.ts`; a clean pass prints nothing and exits 0.'
  - 'After the check, confirm no `calc.js` exists before printing the word.'
checks:
  - name: The file type-checks under a noEmit pass
    run: cd /home/learner/lab/building-and-bundling/gate && tsc --noEmit calc.ts && echo ok
    expect: ok
  - name: The noEmit pass wrote no JavaScript
    run: cd /home/learner/lab/building-and-bundling/gate && tsc --noEmit calc.ts && test ! -f calc.js && echo checked-no-output
    expect: checked-no-output
solution: |
  mkdir -p ~/lab/building-and-bundling/gate
  cd ~/lab/building-and-bundling/gate
  cat > calc.ts <<'EOF'
  const base: number = 10
  console.log(base * 2)
  EOF
  tsc --noEmit calc.ts && test ! -f calc.js && echo checked-no-output
```

```task
id: tab-stop-broken-build
title: Stop a broken build from emitting
goal: |
  Work in `~/lab/building-and-bundling/stop`. Write `broken.ts` with a deliberate type error — `const count: number = "ten"`. First show the default emits anyway: `tsc broken.ts` reports the error but still writes `broken.js`. Then delete it and run `tsc --noEmitOnError broken.ts`, which reports the same error and writes nothing.

  The final check confirms that after the `noEmitOnError` run, no `broken.js` exists:

  ```
  no-emit-on-error
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/stop
hints:
  - 'The error is a `string` assigned to a `number`, which is TS2322.'
  - 'A plain `tsc broken.ts` exits non-zero but still emits `broken.js`.'
  - 'Delete `broken.js`, then run `tsc --noEmitOnError broken.ts`; it emits nothing.'
checks:
  - name: The default emit writes the JS despite the error
    run: cd /home/learner/lab/building-and-bundling/stop && rm -f broken.js; tsc broken.ts >/dev/null 2>&1; test -f broken.js && echo emitted-anyway
    expect: emitted-anyway
  - name: noEmitOnError writes nothing on a failed check
    run: cd /home/learner/lab/building-and-bundling/stop && rm -f broken.js; tsc --noEmitOnError broken.ts >/dev/null 2>&1; test ! -f broken.js && echo no-emit-on-error
    expect: no-emit-on-error
solution: |
  mkdir -p ~/lab/building-and-bundling/stop
  cd ~/lab/building-and-bundling/stop
  cat > broken.ts <<'EOF'
  const count: number = "ten"
  console.log(count)
  EOF
  tsc broken.ts; ls broken.js
  rm -f broken.js
  tsc --noEmitOnError broken.ts; test ! -f broken.js && echo no-emit-on-error
```
