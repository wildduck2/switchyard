---
id: the-language-service
title: "The language service"
summary: "Hover types, completions, go to definition, the red squiggles and rename all come from one API, the language service. It wraps the checker in a layer built for editors. It tracks the version of each file, so it can answer fast while you type, and it answers by position in the file rather than by node. This lesson stands up a language service over a file in memory and asks it for a hover and the diagnostics, the two calls an editor makes all the time. Then it edits the file and shows why the version number matters."
minutes: 25
objectives:
  - "Explain what the language service adds over the raw checker"
  - "Implement the `LanguageServiceHost` interface for files in memory"
  - "Ask for hover information with `getQuickInfoAtPosition`"
  - "Read editor diagnostics with `getSemanticDiagnostics`"
  - "Bump the script version after an edit, so that the service sees the new text"
sources:
  - title: "TypeScript wiki: Using the Compiler API, the language service"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API#incremental-build-support-using-the-language-services
  - title: "TypeScript wiki: Using the Compiler API"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
resources:
  - title: "TypeScript wiki: Writing a Language Service Plugin"
    url: https://github.com/microsoft/TypeScript/wiki/Writing-a-Language-Service-Plugin
    kind: docs
    note: "How editors and tools extend the classic service. A plugin wraps the same service that you build in this lesson."
  - title: "Language Server Protocol"
    url: https://microsoft.github.io/language-server-protocol/
    kind: reference
    note: "The protocol that editors use to talk to language servers. The classic `tsserver` has a protocol of its own, and the native compiler of TypeScript 7 ships a language server for editors."
---

## The API that editors use

A code editor asks the compiler thousands of questions a minute. What is the type under the cursor, what can I complete here, where is this defined and what is wrong on this line? It asks again on every keystroke. A raw `Program` is the wrong shape for that, because it is a snapshot, and rebuilding it from scratch on every edit is far too slow. The *language service* is the compiler packaged for this job. It keeps programs warm between edits and answers queries by *position*, a character offset into the file, rather than by node. The classic editor server, `tsserver`, is built on it, so hovers, completions and rename in an editor on TypeScript 6 all go through this API. TypeScript 7 answers the same questions from the language server of its native compiler, and the classic service in `typescript6` is still the clearest place to learn the model.

To use it you give it a *host*, an object that tells the service how to find files, which version each file is on and which compiler options to use. `service.ts` builds a service over one file in memory. It asks for a hover and the type errors, then edits the file.

```console runnable
$ mkdir -p ~/lab/the-compiler-api/editor

$ cd ~/lab/the-compiler-api/editor

$ cat > service.ts <<'EOF'
import ts from "typescript6"

const code = `const greeting = "hello"
const shout = greeting.toUpperCase()
const n: number = "oops"
`

const files: Record<string, { text: string; version: number }> = {
  "app.ts": { text: code, version: 0 },
}

const host: ts.LanguageServiceHost = {
  getScriptFileNames: () => Object.keys(files),
  getScriptVersion: (f) => String(files[f]?.version ?? 0),
  getScriptSnapshot: (f) => {
    if (files[f]) return ts.ScriptSnapshot.fromString(files[f].text)
    const t = ts.sys.readFile(f)
    return t === undefined ? undefined : ts.ScriptSnapshot.fromString(t)
  },
  getCurrentDirectory: () => ts.sys.getCurrentDirectory(),
  getCompilationSettings: () => ({ strict: true }),
  getDefaultLibFileName: (o) => ts.getDefaultLibFilePath(o),
  fileExists: ts.sys.fileExists,
  readFile: ts.sys.readFile,
  readDirectory: ts.sys.readDirectory,
  directoryExists: ts.sys.directoryExists,
  getDirectories: ts.sys.getDirectories,
}

const service = ts.createLanguageService(host, ts.createDocumentRegistry())

// Hover (quick info) over `greeting` where it is used on line 2.
const pos = code.indexOf("greeting.toUpperCase")
const info = service.getQuickInfoAtPosition("app.ts", pos)
console.log("hover:", info ? ts.displayPartsToString(info.displayParts) : "none")

// The editor's red squiggles: semantic diagnostics.
for (const d of service.getSemanticDiagnostics("app.ts")) {
  console.log("TS" + d.code + ":", ts.flattenDiagnosticMessageText(d.messageText, " "))
}

// Fix the error in the text, but keep the old version number.
files["app.ts"].text = code.replace('"oops"', "42")
console.log("errors after the edit:", service.getSemanticDiagnostics("app.ts").length)

// Bump the version, as an editor does on every keystroke.
files["app.ts"].version++
console.log("errors after the bump:", service.getSemanticDiagnostics("app.ts").length)
EOF

$ tsx service.ts
hover: const greeting: "hello"
TS2322: Type 'string' is not assignable to type 'number'.
errors after the edit: 1
errors after the bump: 0
```

## The two answers

`getQuickInfoAtPosition("app.ts", pos)` is the hover. It takes a file name and a character offset, here the index of `greeting` on line 2. It returns the quick info that an editor shows in the tooltip, `const greeting: "hello"`, which is the declaration and its inferred literal type. The text comes back as an array of `displayParts`. Each part is a piece of the text tagged as a keyword, a name, a type or punctuation, so that an editor can color it. `displayPartsToString` joins the parts into the plain string.

`getSemanticDiagnostics("app.ts")` is the red squiggles. It returns the one type error in the file, `const n: number = "oops"`, as a `Diagnostic`.

- `code` is the number `2322`, the same TS2322 that you see in the terminal and in your editor.
- `messageText` is the message. For a complex error it is a chain of nested messages, so `flattenDiagnosticMessageText` collapses it into one string, joined with the separator that you pass, here a space.

These are the same diagnostics that `tsc` reports. The service computes them for one file, on demand.

## The host and the version numbers

The `LanguageServiceHost` is the interface that you implement. Most of its methods in this host forward to `ts.sys`, the real file system of the compiler. That is how the service still loads the built-in `lib.d.ts` files and knows what `toUpperCase` is. `getDefaultLibFileName` tells the service where those files are, and `ts.getDefaultLibFilePath(o)` returns the right path for the options. Two methods are specific to editors.

- `getScriptSnapshot(f)` hands the service the current text of a file, wrapped as a `ScriptSnapshot`. For the file in memory the text comes from the `files` record, and for anything else it falls back to the disk.
- `getScriptVersion(f)` returns a string that must change whenever the text of the file changes. This is the trick behind the speed of the service. When you ask a question, the service compares the version of each file with the one that it saw last time. It reuses everything that did not change and parses again only what did.

The last two lines of the output show that rule at work.

- The script replaced `"oops"` with `42` in the text but kept version `0`. `errors after the edit: 1` means that the service still answered from the old text, because the version told it that nothing had changed.
- The script then added one to the version. `errors after the bump: 0` means that the service read the new snapshot and found no error.

In an editor, the version goes up on every keystroke.

`createLanguageService(host, documentRegistry)` builds the service. The `DocumentRegistry` is a cache of parsed files that several services can share, so an editor with many open projects reuses one registry. Then you ask the service questions by file and position for as long as you keep it alive.

```quiz
id: ca-service-what
question: "What does the language service give you that calling a `Program` and its checker directly does not?"
options:
  - text: "Queries by position, such as a hover, completions or diagnostics at an offset, and version tracking that reuses unchanged files, because an editor needs fast answers on every edit"
    correct: true
  - "Access to types, because the raw checker cannot report types"
  - "The ability to emit JavaScript, because a `Program` cannot emit"
  - "Nothing, because it is the same object under a different name"
explain: "The service wraps the checker for editor use. It answers by character position and tracks the version of each file, so that it parses again only what changed. That is what makes a query on every keystroke affordable."
```

```quiz
id: ca-service-version
question: "Why must `getScriptVersion` return a different string when the text of a file changes?"
options:
  - text: "The service compares versions to decide what to reuse, because with an unchanged version it keeps the old parse and answers against the old text"
    correct: true
  - "The version appears in the hover tooltip, because editors show it"
  - "It is used only for logging, because the service reads the text anyway"
  - "It selects which TypeScript version to load, because the host picks the compiler"
explain: "Version strings are how the service caches. A new version tells it that the file changed and must be parsed again. In the demo, the edit with the old version still reported one error, and the bump brought it to zero."
```

```mistakes
- **Returning a constant from `getScriptVersion` in a service that edits files.** The service serves stale results, as the demo showed. Change the version string on every edit of the text.
- **Leaving out `getDefaultLibFileName`.** The host type requires it, so `tsc` reports the missing property. `tsx` runs without a type check, though, and the first query then throws `host.getDefaultLibFileName is not a function`.
- **Returning a wrong path from `getDefaultLibFileName`.** Return `"lib.d.ts"` instead of `ts.getDefaultLibFilePath(o)` and the service cannot find the built-in declarations. The file fills with phantom errors such as `Property 'toUpperCase' does not exist on type '"hello"'`, and the global diagnostics say `Cannot find global type 'Array'`.
- **Reading `info.displayParts` as a string.** It is an array of tagged parts. Join it with `ts.displayPartsToString`.
- **Treating `messageText` as always a string.** For a chained error it is a nested object. Use `ts.flattenDiagnosticMessageText` to get one line.
- **Building a new service for every query.** Build it once and keep it, because the whole point is that it stays warm between questions.
```

## Practice

```task
id: language-service-hover-and-diagnostics
title: Drive a hover and a diagnostic through the service
goal: |
  Work in `~/lab/the-compiler-api/service`. Write `hover.ts` that stands
  up a language service over one file in memory, `main.ts`, whose
  contents are two lines, `const title = "ready"` and
  `const size: number = title`.

  The script prints two lines.

  - `hover: ` followed by the quick info for `title` on line 1.
  - `TS` followed by the code of the one semantic diagnostic, a colon, a
    space and its message.

  The first check looks for `createLanguageService` in `hover.ts` and
  expects `ok`. The second runs `tsx hover.ts` and expects
  `hover: const title: "ready"` and
  `TS2322: Type 'string' is not assignable to type 'number'.`.
folder: /home/learner/lab/the-compiler-api/service
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/service
hints:
  - 'Implement `ts.LanguageServiceHost` with `getScriptFileNames`, `getScriptVersion`, `getScriptSnapshot` built on `ts.ScriptSnapshot.fromString`, `getCompilationSettings` returning `{ strict: true }` and `getDefaultLibFileName: (o) => ts.getDefaultLibFilePath(o)`. A constant version is fine here, because the file never changes. Forward the other methods to `ts.sys`.'
  - 'The hover is `service.getQuickInfoAtPosition("main.ts", code.indexOf("title"))`, and `ts.displayPartsToString(info.displayParts)` turns it into text.'
  - 'Loop over `service.getSemanticDiagnostics("main.ts")` and print `d.code` and `ts.flattenDiagnosticMessageText(d.messageText, " ")`.'
checks:
  - name: It creates a language service
    run: cd /home/learner/lab/the-compiler-api/service && grep -q 'createLanguageService' hover.ts && echo ok
    expect: ok
  - name: It prints the hover and the diagnostic
    run: cd /home/learner/lab/the-compiler-api/service && tsx hover.ts
    expect: |
      hover: const title: "ready"
      TS2322: Type 'string' is not assignable to type 'number'.
solution: |
  mkdir -p ~/lab/the-compiler-api/service
  cd ~/lab/the-compiler-api/service
  cat > hover.ts <<'EOF'
  import ts from "typescript6"

  const code = `const title = "ready"
  const size: number = title
  `

  const files: Record<string, { text: string; version: number }> = {
    "main.ts": { text: code, version: 0 },
  }

  const host: ts.LanguageServiceHost = {
    getScriptFileNames: () => Object.keys(files),
    getScriptVersion: (f) => String(files[f]?.version ?? 0),
    getScriptSnapshot: (f) => {
      if (files[f]) return ts.ScriptSnapshot.fromString(files[f].text)
      const t = ts.sys.readFile(f)
      return t === undefined ? undefined : ts.ScriptSnapshot.fromString(t)
    },
    getCurrentDirectory: () => ts.sys.getCurrentDirectory(),
    getCompilationSettings: () => ({ strict: true }),
    getDefaultLibFileName: (o) => ts.getDefaultLibFilePath(o),
    fileExists: ts.sys.fileExists,
    readFile: ts.sys.readFile,
    readDirectory: ts.sys.readDirectory,
    directoryExists: ts.sys.directoryExists,
    getDirectories: ts.sys.getDirectories,
  }

  const service = ts.createLanguageService(host, ts.createDocumentRegistry())

  const info = service.getQuickInfoAtPosition("main.ts", code.indexOf("title"))
  console.log("hover:", info ? ts.displayPartsToString(info.displayParts) : "none")

  for (const d of service.getSemanticDiagnostics("main.ts")) {
    console.log("TS" + d.code + ":", ts.flattenDiagnosticMessageText(d.messageText, " "))
  }
  EOF
  tsx hover.ts
```
