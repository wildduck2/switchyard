---
id: the-compiler-api-surface
title: "The compiler API surface"
summary: "The program that `tsc` runs is also a library that you can call. It parses your code, type-checks it and hands you the tree and the types that it built. TypeScript 7 moved that library. The native `tsc` is a Go binary, so the root of the `typescript` package on npm is now a version shim. Its JavaScript API is split into new `typescript/unstable/*` entry points, and the complete classic API still ships in the 6.x package. This lesson probes all three, then creates a real `Program` from strings in memory and reads its diagnostics."
minutes: 26
objectives:
  - "Explain that the compiler is also a callable library, not only a command"
  - "Find the JavaScript API of TypeScript 7 in its split `typescript/unstable/*` entry points"
  - "Explain why the complete classic API ships as the `typescript6` package"
  - "Create a `Program` in memory and read its syntactic and semantic diagnostics"
sources:
  - title: "TypeScript wiki: Using the Compiler API"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "TypeScript blog: A 10x faster TypeScript"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
  - title: "microsoft/typescript-go: the native port"
    url: https://github.com/microsoft/typescript-go
resources:
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
    kind: reference
    note: "Paste any snippet and see the exact tree, the kind of each node and the compiler API calls that build it. Keep it open beside every lesson in this module."
  - title: "ts-morph"
    url: https://ts-morph.com/
    kind: docs
    note: "A friendlier wrapper over the classic compiler API. This module uses the raw API, so that you understand what a wrapper like this one wraps."
---

## The compiler is a library too

Every time you run `tsc`, a program reads your files, builds a tree from them, works out the type of every expression, reports the errors and emits JavaScript. All of that is also a library that you can `import` and drive yourself. That library is how editors show red squiggles and hover types, how the type-aware rules of ESLint reach your types and how a codemod rewrites a thousand files without a regex. This module builds a small toolkit on it, one piece in each lesson, and ends with a working codemod.

One thing needs settling before you import anything, because TypeScript 7 changed where the library lives.

## In TypeScript 7 the `typescript` package is a shim

For a decade the `typescript` package was the compiler. `import ts from "typescript"` gave you `ts.createProgram`, `ts.createSourceFile`, the type checker, the transformer API and everything else. TypeScript 7 rewrote the compiler in Go and ships it as a native binary, and [[the-native-compiler-and-migration]] covers that port. A Go binary is not a JavaScript module, so the root of the `typescript` package on npm is now a thin shim that carries the version number and little else. `surface-probe.cjs` asks three entry points what they hold.

```console runnable
$ mkdir -p ~/lab/the-compiler-api/api

$ cd ~/lab/the-compiler-api/api

$ cat > surface-probe.cjs <<'EOF'
const seven = require("typescript")
console.log("typescript (7) keys:", Object.keys(seven).join(", "))
console.log("typescript (7) .createProgram:", typeof seven.createProgram)
console.log("typescript (7) .version:", seven.version)

const six = require("typescript6")
console.log("typescript6 .createProgram:", typeof six.createProgram)
console.log("typescript6 .version:", six.version)

const ast = require("typescript/unstable/ast")
console.log("unstable/ast SyntaxKind.CallExpression:", ast.SyntaxKind.CallExpression)
console.log("unstable/ast tokenToString(EqualsToken):", ast.tokenToString(ast.SyntaxKind.EqualsToken))
EOF

$ node surface-probe.cjs
typescript (7) keys: version, versionMajorMinor
typescript (7) .createProgram: undefined
typescript (7) .version: 7.0.2
typescript6 .createProgram: function
typescript6 .version: 6.0.3
unstable/ast SyntaxKind.CallExpression: 214
unstable/ast tokenToString(EqualsToken): =
```

Read the output from the top.

- The `typescript` package exposes exactly two keys, `version` and `versionMajorMinor`.
- `createProgram` on it is `undefined`, so the classic API is gone from the main entry point.
- Its version is `7.0.2`, the native compiler.
- `typescript6` still has `createProgram` as a function, at version `6.0.3`.
- `typescript/unstable/ast` loads, `SyntaxKind.CallExpression` is `214` and `tokenToString` turns the kind of the `=` token back into the string `=`.

There are two ways to get the API back, and the next two sections cover them.

## The split entry points: `typescript/unstable/*`

The native compiler does expose a JavaScript API, but not on the package root. TypeScript 7 splits it into separate entry points under `typescript/unstable/`. The `exports` map in the `package.json` of the package lists every one of them.

```console runnable
$ node -p 'Object.keys(require("typescript/package.json").exports).join("\n")'
./package.json
.
./unstable/sync
./unstable/async
./unstable/fs
./unstable/proto
./unstable/ast
./unstable/ast/is
./unstable/ast/factory
./unstable/ast/utils
./unstable/ast/scanner
./unstable/ast/visitor
./unstable/ast/clone
```

`node -p` evaluates the expression and prints the result. `require("typescript/package.json")` loads the manifest, which the package exports on purpose, and `Object.keys` lists the paths of its `exports` map.

- `.` is the package root, the version shim from the probe.
- `./unstable/sync` is the synchronous API. Its exports include `API`, `Program`, `Checker`, `Project` and `Emitter`.
- `./unstable/async` is the same API with asynchronous calls.
- `./unstable/fs` holds `createVirtualFileSystem`, an in-memory file system.
- `./unstable/proto` holds helpers for the protocol that the API speaks to the native binary.
- `./unstable/ast` is the syntax tree, with `SyntaxKind`, the scanner and the walking helpers. The probe called into it.
- `./unstable/ast/is` holds the `isX` type guards, such as `isCallExpression`.
- `./unstable/ast/factory` holds the `createX` builders for new nodes.
- `./unstable/ast/visitor` holds `visitNode` and `visitEachChild`.
- `./unstable/ast/utils`, `./unstable/ast/scanner` and `./unstable/ast/clone` hold small helpers, the scanner functions on their own and deep cloning of nodes.

These are real, callable pieces of the native compiler. The word *unstable* in each path is literal. The names may still change in a later release, so pin the TypeScript version when you build on them and read the release notes before you upgrade.

`Program` and `Checker` live in the synchronous entry point, but they hang off a stateful `API` object that drives the native binary. That is heavier than the classic one-call `createProgram`. For learning the concepts of a tree, a checker, a transformer and a codemod, the classic API is clearer and complete, so the rest of this module uses it.

## The classic API: the `typescript6` package

The probe showed that `typescript6` still has `createProgram`, at version `6.0.3`. The 6.x line is the last compiler written in JavaScript, and it ships the entire classic API unchanged. Real tooling relies on it today for that reason. typescript-eslint parses with it, as [[linting-and-formatting]] shows, and wrappers such as ts-morph are built on it. The sandbox installs it as `typescript6` beside the native `typescript`, the same way that you keep TypeScript 6 around for the linter. So `import ts from "typescript6"` works from anywhere under your lab with no extra install.

The rule for this module follows. Every file that drives the compiler starts with `import ts from "typescript6"`.

## Creating a Program from strings

A `Program` is the model that the compiler has of a whole compilation, with the set of files, the options and the type information that ties them together. You usually give `createProgram` a list of file names and let it read the disk. You can also feed it files from memory by overriding `readFile` on its compiler host. That makes a self-contained demo, with no files on disk and nothing to clean up.

```console runnable
$ cat > surface.ts <<'EOF'
import ts from "typescript6"

const files: Record<string, string> = {
  "main.ts": `export const total = add(2, 3)\nfunction add(a: number, b: number) { return a + b }\n`,
}

const host = ts.createCompilerHost({})
const original = host.readFile
host.readFile = (name) => (name in files ? files[name] : original.call(host, name))
host.fileExists = (name) => name in files || ts.sys.fileExists(name)

const program = ts.createProgram(["main.ts"], { noEmit: true, strict: true }, host)

console.log("typescript6 version:", ts.version)
console.log("files loaded:", program.getSourceFiles().length)
console.log("source files in program:", program.getSourceFiles().filter((f) => !f.isDeclarationFile).map((f) => f.fileName).join(", "))
console.log("syntactic diagnostics:", program.getSyntacticDiagnostics().length)
console.log("semantic diagnostics:", program.getSemanticDiagnostics().length)
EOF

$ tsx surface.ts
typescript6 version: 6.0.3
files loaded: 83
source files in program: main.ts
syntactic diagnostics: 0
semantic diagnostics: 0
```

`tsx` strips the types and runs the file, and every file in this module runs the same way. The script works in these steps.

- `createCompilerHost` builds the object that the compiler uses to touch the outside world, to read a file, check that one exists and write output.
- The new `readFile` returns `main.ts` from the `files` record and passes every other name to the original, which reads the disk. The new `fileExists` accepts `main.ts` in the same way.
- `createProgram` reads and parses `main.ts` and every library file that it needs. The type check itself waits until something asks for it, such as the semantic diagnostics.
- `files loaded: 83` counts everything in the program. That is `main.ts` plus 82 built-in declaration files, `lib.es5.d.ts`, `lib.es2015.d.ts` and the rest, which describe `Array`, `Promise` and the other globals.
- The filter on `isDeclarationFile` drops those, so `source files in program` shows only `main.ts`.
- The two diagnostics calls are the two phases of finding errors. *Syntactic* diagnostics are parse errors, such as a missing brace. *Semantic* diagnostics are type errors, such as a call with an argument of the wrong type. Both are `0`, because the program is valid.

```quiz
id: ca-surface-shim
question: "On TypeScript 7, `import ts from \"typescript\"` gives you an object with `version`, but `ts.createProgram` is `undefined`. Why?"
options:
  - text: "The native compiler is a Go binary, so the `typescript` package root is only a version shim, because the classic JavaScript API now ships as `typescript6` and the native one lives under `typescript/unstable/*`"
    correct: true
  - "The install is broken, because a full install restores `createProgram`"
  - "`createProgram` was renamed to `createProject` on the same package, because TypeScript 7 works with projects"
  - "The API appears only after you enable it, because it sits behind a compiler flag"
explain: "The compiler of TypeScript 7 is native code, so the npm `typescript` package no longer carries the JavaScript API on its root. The complete classic API is the `typescript6` package, and the native API is split into `typescript/unstable/*` entry points."
```

```mistakes
- **Importing `typescript` for the API and finding everything `undefined`.** On TypeScript 7 the package root is a shim. Import `typescript6` for the classic API, or a `typescript/unstable/*` entry point for the native one.
- **Treating `typescript/unstable/*` as stable.** The `unstable` segment is literal. Pin your TypeScript version and expect names to move in a later release.
- **Forgetting the built-in declaration files when counting source files.** `getSourceFiles()` includes the `lib.*.d.ts` files, 82 of them in the demo. Filter on `isDeclarationFile` when you want only your own code.
- **Reaching for the raw API when a wrapper would do.** For everyday scripting, ts-morph wraps this API in something gentler. Learn the raw calls first, so that you know what the wrapper does for you.
```

## Practice

```task
id: compiler-api-first-program
title: Build a Program and count its diagnostics
goal: |
  Work in `~/lab/the-compiler-api/surface`. Write `program.ts` that imports
  `typescript6` and builds a `Program` in memory from one file,
  `greeter.ts`. The contents of `greeter.ts` are the line
  `export const hi = greet("Ada")`, a newline, the line
  `function greet(name: string) { return "hi " + name }` and a newline.

  The script prints three lines.

  - `version ` followed by `ts.version`.
  - `files main: ` followed by the names of the files that are not
    declaration files, joined by a comma and a space.
  - `errors: ` followed by the number of semantic diagnostics.

  The first check looks for `from "typescript6"` in `program.ts` and
  expects `ok`. The second runs `tsx program.ts` and expects
  `version 6.0.3`, `files main: greeter.ts` and `errors: 0`.
folder: /home/learner/lab/the-compiler-api/surface
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/surface
hints:
  - 'Make the host with `const host = ts.createCompilerHost({})`. Wrap `host.readFile` so that it returns your in-memory file, and set `host.fileExists` so that it accepts that name.'
  - 'Drop the declaration files with `program.getSourceFiles().filter((f) => !f.isDeclarationFile)`.'
  - 'The number of semantic diagnostics is `program.getSemanticDiagnostics().length`.'
checks:
  - name: It imports the classic API, not the TS7 shim
    run: cd /home/learner/lab/the-compiler-api/surface && grep -q 'from "typescript6"' program.ts && echo ok
    expect: ok
  - name: Running it prints the version, the file, and zero errors
    run: cd /home/learner/lab/the-compiler-api/surface && tsx program.ts
    expect: |
      version 6.0.3
      files main: greeter.ts
      errors: 0
solution: |
  mkdir -p ~/lab/the-compiler-api/surface
  cd ~/lab/the-compiler-api/surface
  cat > program.ts <<'EOF'
  import ts from "typescript6"

  const files: Record<string, string> = {
    "greeter.ts": `export const hi = greet("Ada")\nfunction greet(name: string) { return "hi " + name }\n`,
  }

  const host = ts.createCompilerHost({})
  const original = host.readFile
  host.readFile = (name) => (name in files ? files[name] : original.call(host, name))
  host.fileExists = (name) => name in files || ts.sys.fileExists(name)

  const program = ts.createProgram(["greeter.ts"], { noEmit: true, strict: true }, host)
  const sources = program.getSourceFiles().filter((f) => !f.isDeclarationFile)

  console.log("version " + ts.version)
  console.log("files main: " + sources.map((f) => f.fileName).join(", "))
  console.log("errors: " + program.getSemanticDiagnostics().length)
  EOF
  tsx program.ts
```
