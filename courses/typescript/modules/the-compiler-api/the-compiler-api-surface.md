---
id: the-compiler-api-surface
title: "The compiler API surface"
summary: "The same program that `tsc` runs is available as a library you can call — it will parse your code, type-check it, and hand you the tree and the types it built — but TypeScript 7 moved that library: the native `tsc` is a Go binary, so the `typescript` package on npm is now just a version shim, its JavaScript API split into new `typescript/unstable/*` entry points, while the complete classic API still ships as the 6.x package; this lesson probes all three, then creates a real in-memory `Program` from strings and reads its diagnostics."
minutes: 26
objectives:
  - "Explain that the compiler is also a callable library, not only a command"
  - "Find the JavaScript API in TypeScript 7's split `typescript/unstable/*` entry points"
  - "Explain why the complete classic API ships as the `typescript6` package"
  - "Create an in-memory `Program` and read its syntactic and semantic diagnostics"
sources:
  - title: "Using the Compiler API (TypeScript wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "A 10x Faster TypeScript (TypeScript Blog)"
    url: https://devblogs.microsoft.com/typescript/typescript-native-port/
  - title: "microsoft/typescript-go — the native port"
    url: https://github.com/microsoft/typescript-go
resources:
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
    kind: reference
    note: "Paste any snippet and see the exact tree, node kinds, and the compiler-API calls that build it. Keep it open beside every lesson in this module."
  - title: "ts-morph"
    url: https://ts-morph.com/
    kind: docs
    note: "A friendlier wrapper over the classic compiler API. Worth knowing it exists, but this module uses the raw API so you understand what a wrapper is wrapping."
---

## The compiler is a library too

Every time you run `tsc`, a program reads your files, builds a tree from them, works out the type of every expression, reports the errors, and emits JavaScript. All of that is also available as a library you can `import` and drive yourself. That library is how editors show you red squiggles and hover types, how ESLint's type-aware rules reach your types, and how a codemod rewrites a thousand files without a regex. This module builds a small toolkit on it, one piece per lesson, ending in a working codemod.

There is one thing to settle before importing anything, because TypeScript 7 changed where the library lives.

## In TypeScript 7 the `typescript` package is a shim

For a decade the `typescript` package was the compiler: `import ts from "typescript"` gave you `ts.createProgram`, `ts.createSourceFile`, the type checker, the transformer API — everything. TypeScript 7 rewrote the compiler in Go and ships it as a native binary (see [[the-native-compiler-and-migration]]). A Go binary is not a JavaScript module, so the `typescript` package on npm is now a thin shim: it carries the version number and little else. Prove it:

```console runnable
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

Read that output top to bottom. The `typescript` package exposes exactly two things, `version` and `versionMajorMinor`; `ts.createProgram` on it is `undefined`. The whole classic API is gone from the main entry point. There are two ways to get it back, and this lesson uses both.

## The 7.1 split entry points: `typescript/unstable/*`

The native compiler does expose a JavaScript API, but not on the package root. TypeScript 7 splits it into separate entry points under `typescript/unstable/`, the shape that is stabilising for 7.1. The package's `exports` map lists them:

```text
"."                      → just the version
"./unstable/sync"        → the synchronous API: Program, Checker, Project, Emitter
"./unstable/async"       → the same API, asynchronous
"./unstable/ast"         → the AST: SyntaxKind, the isX type guards, scanners, visitors
"./unstable/ast/factory" → createX / updateX node builders for transformers
"./unstable/fs"          → an in-memory file system
```

The last probe line called into one of them for real: `require("typescript/unstable/ast")` resolved, `SyntaxKind.CallExpression` is `214`, and `tokenToString` turned the `=` token kind back into the string `"="`. These are genuine, callable pieces of the native compiler. The word **unstable** is the compiler team's promise that the names may still move before 7.1 freezes them — so you pin a TypeScript version when you build on them, and you read the release notes before you upgrade.

The synchronous entry point is where `Program` and `Checker` live, but it is built around a stateful `API` object that drives the native binary — a heavier thing than the classic one-call `createProgram`. For learning the concepts — a tree, a checker, a transformer, a codemod — the classic API is clearer and complete, so that is what the rest of this module uses.

## The classic API: the `typescript6` package

The probe showed `typescript6` still has `createProgram` as a function, at version `6.0.3`. The 6.x line is the last JavaScript-based compiler, and it ships the entire classic API unchanged. Real tooling leans on it today for exactly this reason: typescript-eslint parses with it (see [[linting-and-formatting]]), and wrappers like ts-morph are built on it. The sandbox installs it as `typescript6` beside the native `typescript`, so you can `import ts from "typescript6"` from anywhere under your lab with no extra install — the same way you keep TypeScript 6 around for the linter.

So the rule for this module: **`import ts from "typescript6"`** in every file that drives the compiler.

## Creating a Program from strings

A `Program` is the compiler's model of a whole compilation: the set of files, the options, and the type information tying them together. You usually give `createProgram` a list of file names and let it read disk, but you can also feed it files from memory by overriding the compiler host's `readFile`. That makes a self-contained demo — no files on disk, nothing to clean up:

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
console.log("source files in program:", program.getSourceFiles().filter((f) => !f.isDeclarationFile).map((f) => f.fileName).join(", "))
console.log("syntactic diagnostics:", program.getSyntacticDiagnostics().length)
console.log("semantic diagnostics:", program.getSemanticDiagnostics().length)
EOF
$ tsx surface.ts
typescript6 version: 6.0.3
source files in program: main.ts
syntactic diagnostics: 0
semantic diagnostics: 0
```

Four things happened. `createCompilerHost` built the object the compiler uses to touch the outside world — read a file, check it exists, write output — and overriding `readFile` fed it `main.ts` from the record instead of disk. `createProgram` then parsed and bound the program. `getSourceFiles()` returns every file the program loaded, including the built-in `lib.d.ts` declarations, so the filter drops those to show just `main.ts`. And the two diagnostics calls are the compiler's two phases of error-finding: **syntactic** diagnostics are parse errors (a missing brace), **semantic** diagnostics are type errors (calling a function with the wrong argument). Both are zero here because the program is valid.

Run it with `tsx`, which strips the types and runs the file directly. Every file in this module imports `typescript6` and runs the same way.

```quiz
id: ca-surface-shim
question: "On TypeScript 7, `import ts from \"typescript\"` gives you an object with `version` but `ts.createProgram` is `undefined`. Why?"
options:
  - text: "The native compiler is a Go binary, so the `typescript` package is only a version shim; the classic JavaScript API ships as the `typescript6` package, and the native API lives under `typescript/unstable/*`."
    correct: true
  - "The install is broken; reinstalling `typescript` restores `createProgram`."
  - "`createProgram` was renamed to `createProject` in TypeScript 7 and is still on the same package."
  - "You must enable it with a compiler flag before it appears."
explain: "TypeScript 7's compiler is native code, so the npm `typescript` package no longer carries the JS API on its root. The complete classic API is the `typescript6` package, and the native API is split into `typescript/unstable/*` entry points."
```

```mistakes
- **Importing `typescript` for the API and finding everything `undefined`.** On 7 the package root is a shim. Import `typescript6` for the classic API, or a `typescript/unstable/*` entry point for the native one.
- **Treating `typescript/unstable/*` as stable.** The `unstable` segment is literal. Pin your TypeScript version and expect names to move before 7.1 freezes them.
- **Forgetting the built-in declaration files when counting source files.** `getSourceFiles()` includes `lib.*.d.ts`. Filter on `isDeclarationFile` when you only want the user's code.
- **Reaching for the raw API when a wrapper would do.** For everyday scripting, ts-morph wraps this API in something gentler. Learn the raw calls first so you know what it is doing.
```

## Exercise

```task
id: compiler-api-first-program
title: Build a Program and count its diagnostics
goal: |
  Work in `~/lab/the-compiler-api/surface`. Write `program.ts` that imports
  `typescript6`, builds an in-memory `Program` from a single file `greeter.ts`
  whose contents are the string `export const hi = greet("Ada")` followed by a
  newline and `function greet(name: string) { return "hi " + name }`, and prints
  exactly three lines:

  ```
  version 6.0.3
  files main: greeter.ts
  errors: 0
  ```

  The first line prints `version ` and `ts.version`. The second prints
  `files main: ` and the non-declaration file names joined by a comma. The
  third prints `errors: ` and the number of semantic diagnostics.
folder: /home/learner/lab/the-compiler-api/surface
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/surface
hints:
  - 'Override the host: `const host = ts.createCompilerHost({})`, then wrap `host.readFile` to return your in-memory file, and set `host.fileExists` to accept it.'
  - 'Filter declaration files out: `program.getSourceFiles().filter((f) => !f.isDeclarationFile)`.'
  - 'Semantic diagnostics: `program.getSemanticDiagnostics().length`.'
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
