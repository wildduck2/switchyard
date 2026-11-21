---
id: tsc-as-a-build
title: "tsc as a build"
summary: "The same `tsc` that reports type errors is also a build tool. It type-checks and then emits JavaScript, and in TypeScript 7 it is a native compiler that does both much faster than the old one. This lesson shows what `tsc` produces, which is one `.js` per source file with the `import` lines left in place, because `tsc` does not bundle. It also covers the three settings that decide whether it emits at all. `--noEmit` runs a check with no output, the default emits even when the types are wrong, and `noEmitOnError` stops a broken build from writing files."
minutes: 24
objectives:
  - "Use `tsc` as both the type checker and the emitter"
  - "See that `tsc` emits one file per module and never bundles"
  - "Run a check with no output with `--noEmit`"
  - "Know that the default emits even when type-checking fails"
  - "Block emit on a type error with `noEmitOnError`"
sources:
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
  - title: "TSConfig Reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
  - title: "TSConfig Reference: noEmitOnError"
    url: https://www.typescriptlang.org/tsconfig/#noEmitOnError
resources:
  - title: "TypeScript Blog: A 10x Faster TypeScript"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
    kind: article
    note: "The announcement of the port of the compiler to Go, which became the native `tsc` of TypeScript 7, and the speedups that the team measured. The build performance lesson of this module and [[the-native-compiler-and-migration]] build on it."
  - title: "TSConfig Reference: outDir"
    url: https://www.typescriptlang.org/tsconfig/#outDir
    kind: reference
    note: "The option that sends emitted files to a build folder. This lesson uses it, and [[the-project-layout]] sets it up in full."
---

## The compiler is the build

Every other module has run `tsc` to find type errors. That same command is the build step. `tsc` type-checks your code and then *emits* JavaScript from it. Emitting means erasing the types, rewriting newer syntax for the `target` that you ask for and writing a `.js` file for each source file. Checking and emitting are one pass of one tool. There is no separate compile program, because the type checker and the emitter are the same binary.

In TypeScript 7, that binary is a native compiler. The TypeScript team ported the compiler from JavaScript to Go, so both checking and emitting are much faster than in earlier versions. The command line did not change, and `tsc` is still `tsc`. [[the-native-compiler-and-migration]] covers what the native compiler means for large builds.

```console runnable
$ tsc --version
Version 7.0.2
```

`tsc --version` prints the version of the compiler on the path, here `7.0.2`.

## One file in, one file out

The first thing to know about `tsc` as a build tool is what it leaves out. It does not bundle. It compiles each source file to its own output file and leaves the `import` and `export` statements that tie them together where they are. A project of two files becomes a build of two files, still linked by the same imports.

Build a small package of two modules, an entry point that imports a helper, and read what comes out.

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

The `mkdir`, `cd` and `cat` commands print nothing, and `tsc -p .` prints nothing when the build succeeds. `-p .` tells `tsc` to read the `tsconfig.json` in the current folder. That config takes the sources from `src`, writes the output to `dist`, emits ES modules for Node with `nodenext` and targets ES2022 syntax. `ls dist` lists one output file for each source file, `index.js` from `index.ts` and `slug.js` from `slug.ts`.

Now look at the output of the entry point.

```console runnable
$ cat dist/index.js
import { slugify } from "./slug.js";
console.log(slugify("Hello World"));
```

The output is the source with the types erased. `tsc` added a semicolon to each statement, and the `import { slugify } from "./slug.js"` line is still there. `tsc` compiled `index.ts` on its own and `slug.ts` on its own, and left the link between them for the JavaScript runtime to resolve when it loads the files. That is why Node can run the build directly. It follows the import to `slug.js`.

```console runnable
$ node dist/index.js
hello-world
```

`node dist/index.js` prints `hello-world`, the title in lowercase with the space replaced by a hyphen.

For a Node package, this is what you want. You ship the files and let Node resolve the imports. A browser or a CLI that ships as a single file has a problem with a web of linked files, and joining them is the job of a bundler. [[the-project-layout]] sets up the split between `src` and `dist`. The next lesson picks up where `tsc` stops and bundles these files into one.

```quiz
id: tab-no-bundle
question: "You compile a project of two files with `tsc`. What does `dist` contain?"
options:
  - text: "Two files with the `import` between them left in place, because `tsc` writes one file for each source file and does not bundle"
    correct: true
  - "One bundled file, because `tsc` joins the modules"
  - "One file, because `tsc` tree-shakes down to a single entry"
  - "Two files with the imports inlined, because `tsc` removes every import"
explain: "`tsc` compiles each source file to its own output file and leaves the `import` and `export` statements alone. Joining them into one file is bundling, which is the job of a bundler, not of `tsc`."
```

## A pass that only checks, --noEmit

Sometimes you want the check without the output. In continuous integration, you run `tsc` to fail the build when the types are wrong, and the JavaScript comes from a bundler or is not needed at all. `--noEmit` runs the full type check and writes nothing.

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

The `mkdir`, `cd` and `cat` commands print nothing. `tsc --noEmit app.ts` prints nothing too, because the file has no errors, and `echo` prints `exit 0`. `ls` shows that the folder still holds only `app.ts`, so no `app.js` was written. `tsc` checked the file and exited with status 0, because the types are sound. This is the command that a project runs in CI as its type check, apart from whatever produces the code that ships.

## The default emits anyway, and how to stop it

By default, `tsc` emits JavaScript even when the type check fails, and that catches people out. It reports the type error and exits with a status other than 0, but it still writes the `.js` file. The idea is that a type error should not stop you from running the code while you work on it. In a build pipeline, it is usually the wrong default, because a broken build should produce nothing.

See it happen with a file that has a type error.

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

`tsc bad.ts` prints one error, and each part of it has a meaning:

- `bad.ts(1,7)` is the file, line 1 and column 7, where the name `n` starts.
- `error TS2322` is the error code.
- `Type 'string' is not assignable to type 'number'.` says that the string value does not fit the `number` annotation.

`echo` prints `exit 2`. Status 2 means that `tsc` found errors and still wrote the output. `ls` shows `bad.js` next to `bad.ts`, emitted from code that does not type-check. To make the error stop the build, turn on `noEmitOnError`. Then the same error keeps any file from being written.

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

`rm bad.js` prints nothing. `tsc --noEmitOnError bad.ts` prints the same error, and `echo` prints `exit 1`. Status 1 means that `tsc` found errors and skipped the output. `ls` shows only `bad.ts`, because `noEmitOnError` held the emit back when the check failed. A `tsconfig.json` for a package that you ship almost always sets `"noEmitOnError": true`, so that a failed check cannot leave wrong JavaScript in `dist`. [[tsconfig-in-depth]] covers where this setting sits among the other emit options.

```quiz
id: tab-noemitonerror
question: "With the default settings, `tsc` reports a type error and exits with status 2. What is in the output folder?"
options:
  - text: "The emitted `.js` file, because the default emits even on a type error, and only `noEmitOnError` stops it"
    correct: true
  - "Nothing, because a type error always blocks the emit"
  - "Nothing, because a failing exit status deletes the output"
  - "Only a `.d.ts` file, because `tsc` writes declarations but never the `.js` after an error"
explain: "By default, `tsc` emits JavaScript even when the type check fails, so the `.js` is written despite the error, and the exit status is 2. Setting `noEmitOnError: true` makes a failed check stop the emit, with status 1, which is what a build that ships wants."
```

```mistakes
- **Expecting `tsc` to bundle.** It emits one file per module and keeps every import. If you need a single file for a browser or a CLI, use a bundler, because no compiler flag does it.
- **Trusting a build because the files appeared.** The default emits even on a type error. A `dist` folder full of files does not mean that the types were sound. Check the exit status, or set `noEmitOnError`.
- **Running a CI type check without `--noEmit`.** A plain `tsc` in CI scatters `.js` files next to your source. Use `--noEmit` when you want only the check.
- **Reading a failing exit status as no output.** Status 2 from `tsc` means errors and files written, and status 1 means errors and nothing written. The exit status and the emit are two separate decisions.
```

## Practice

```task
id: tab-noemit-gate
title: A type-check-only gate
goal: |
  Work in `~/lab/building-and-bundling/gate`. Write `calc.ts`, which declares `const base: number = 10` and logs `base * 2`. A check with `tsc --noEmit calc.ts` must pass and write no `.js`.

  One check runs `tsc --noEmit calc.ts && echo ok`, which must print `ok`. Another runs the same check, tests that no `calc.js` exists and must print exactly:

  ```
  checked-no-output
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/gate
hints:
  - 'Annotate `base` as `number` so the file type-checks cleanly.'
  - 'Run `tsc --noEmit calc.ts`. A clean pass prints nothing and exits with status 0.'
  - 'After the check, confirm that no `calc.js` exists before you print the word.'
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
  Work in `~/lab/building-and-bundling/stop`. Write `broken.ts` with a deliberate type error, `const count: number = "ten"`. First show that the default emits anyway. `tsc broken.ts` reports the error but still writes `broken.js`. Then delete it and run `tsc --noEmitOnError broken.ts`, which reports the same error and writes nothing.

  One check deletes `broken.js`, runs `tsc broken.ts` and must print `emitted-anyway`, because the file comes back. Another deletes it again, runs `tsc --noEmitOnError broken.ts`, tests that no `broken.js` exists and must print exactly:

  ```
  no-emit-on-error
  ```
setup: |
  mkdir -p /home/learner/lab/building-and-bundling/stop
hints:
  - 'The error is a `string` assigned to a `number`, which is TS2322.'
  - 'A plain `tsc broken.ts` exits non-zero but still emits `broken.js`.'
  - 'Delete `broken.js`, then run `tsc --noEmitOnError broken.ts`. It emits nothing.'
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
