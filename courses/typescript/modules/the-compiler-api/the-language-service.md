---
id: the-language-service
title: "The language service"
summary: "Every editor feature — hover types, completions, go-to-definition, the red squiggles, rename — comes from one API, the language service, which wraps the checker in a layer built for editors: it tracks file versions so it can answer fast as you type, and it answers by position in the file rather than by node; this lesson stands up a language service over an in-memory file and asks it for a hover and the diagnostics, the same two calls an editor makes constantly."
minutes: 25
objectives:
  - "Explain what the language service adds over the raw checker"
  - "Implement the `LanguageServiceHost` interface for in-memory files"
  - "Ask for hover info with `getQuickInfoAtPosition`"
  - "Read editor diagnostics with `getSemanticDiagnostics`"
sources:
  - title: "Using the Compiler API — the Language Service"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API#incremental-build-support-using-the-language-services
  - title: "Using the Compiler API (TypeScript wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
resources:
  - title: "Language Service Plugins"
    url: https://github.com/microsoft/TypeScript/wiki/Writing-a-Language-Service-Plugin
    kind: docs
    note: "How editors and tools extend the service. The same host interface you implement here is what a plugin hooks into."
  - title: "Language Server Protocol"
    url: https://microsoft.github.io/language-server-protocol/
    kind: reference
    note: "The editor-agnostic protocol. The TS language service is what sits behind the TypeScript language server that speaks LSP to your editor."
---

## The API editors actually use

A code editor asks the compiler thousands of questions a minute: what is the type under the cursor, what can I complete here, where is this defined, what is wrong on this line — and it asks again on every keystroke. The raw `Program` is the wrong shape for that: it is a snapshot, and rebuilding it from scratch on every edit would be far too slow. The **language service** is the compiler packaged for this job. It keeps programs warm between edits, answers queries by **position** (a character offset) rather than by node, and is the single source behind every editor feature. typescript-eslint's type-aware rules, your editor's hovers, and "rename symbol" all go through it.

To use it you give it a **host** — an object that tells the service how to find files, what version each file is on, and what compiler options to use. Here is a service over one in-memory file, answering a hover and reporting a type error:

```console runnable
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
EOF
$ tsx service.ts
hover: const greeting: "hello"
TS2322: Type 'string' is not assignable to type 'number'.
```

## The two answers

`getQuickInfoAtPosition("app.ts", pos)` is the hover. It took a file name and a character offset — the index of `greeting` on line 2 — and returned the quick-info the editor shows in the tooltip: `const greeting: "hello"`, the declaration and its inferred literal type. The text comes back as an array of `displayParts` (each a piece tagged with whether it is a keyword, a type, punctuation, so the editor can colour it), and `displayPartsToString` joins them into the plain string.

`getSemanticDiagnostics("app.ts")` is the red squiggles. It returned the one type error in the file — `const n: number = "oops"` — as a `Diagnostic` with a numeric `code` (`2322`, the same `TS2322` you see in the terminal and your editor) and a `messageText`. The message can be a nested chain for complex errors, so `flattenDiagnosticMessageText` collapses it to one string. These are the identical diagnostics `tsc` produces; the service just computes them per file, on demand.

## The host and the version numbers

The `LanguageServiceHost` is the interface you implement. Most of its methods here just forward to `ts.sys` (the compiler's real file system), which is why the service can still load the built-in `lib.d.ts` to know what `toUpperCase` is. The two methods that matter are the editor-specific ones:

- `getScriptSnapshot(f)` hands the service the current text of a file, wrapped as a `ScriptSnapshot`. For the in-memory file it comes from the record; for anything else it falls back to reading disk.
- `getScriptVersion(f)` returns a string that **changes whenever the file's text changes**. This is the whole trick behind the service being fast: when you ask a question, the service compares each file's version against the last time it saw it, reuses everything that did not change, and only reparses what did. In an editor, the version bumps on every keystroke. Here it is a fixed `0` because the file never changes.

`createLanguageService(host, documentRegistry)` builds the service; the `DocumentRegistry` is a cache of parsed files that can be shared across several services (an editor with many open projects reuses one registry). Then you ask it questions by file and position for as long as you keep it alive.

```quiz
id: ca-service-what
question: "What does the language service give you that calling the `Program`/checker directly does not?"
options:
  - text: "Position-based queries (hover, completions, diagnostics at an offset) and version tracking that reuses unchanged files, so it answers fast on every edit — the model editors need."
    correct: true
  - "Access to types; the raw checker cannot report types."
  - "The ability to emit JavaScript, which the Program cannot do."
  - "Nothing — it is the same object under a different name."
explain: "The service wraps the checker for editor use: it answers by character position and tracks file versions so it only reparses what changed, which is what makes per-keystroke queries affordable."
```

```quiz
id: ca-service-version
question: "Why must `getScriptVersion` return a different string when a file's text changes?"
options:
  - text: "The service compares versions to know what to reuse; if the version does not change after an edit, the service keeps stale parse results and answers against old text."
    correct: true
  - "The version is shown in the hover tooltip."
  - "It is only used for logging and can be any constant."
  - "It selects which TypeScript version to load."
explain: "Version strings are how the service caches. A bumped version tells it the file changed and must be reparsed; a version that never changes makes the service serve answers from the old snapshot."
```

```mistakes
- **Returning a constant from `getScriptVersion` in a service that edits files.** The service will serve stale results. Bump the version string on every text change.
- **Forgetting `getDefaultLibFileName`.** Without it the service has no `lib.d.ts`, so built-ins like `toUpperCase` and `Array` are unknown and every file is full of phantom errors.
- **Reading `info.displayParts` as a string.** It is an array of tagged parts. Join it with `ts.displayPartsToString`.
- **Treating `messageText` as always a string.** For chained errors it is a nested object. Use `ts.flattenDiagnosticMessageText` to get one line.
- **Rebuilding the service per query.** Build it once and keep it; the whole point is that it stays warm between questions.
```

## Exercise

```task
id: language-service-hover-and-diagnostics
title: Drive a hover and a diagnostic through the service
goal: |
  Work in `~/lab/the-compiler-api/service`. Stand up a language service over one
  in-memory file `main.ts` with these contents:

  ```
  const title = "ready"
  const size: number = title
  ```

  Print two lines. First, the hover over `title` on line 1, as
  `hover: <quick info>`. Second, the one semantic diagnostic, as
  `TS<code>: <message>`. The output must be exactly:

  ```
  hover: const title: "ready"
  TS2322: Type 'string' is not assignable to type 'number'.
  ```
folder: /home/learner/lab/the-compiler-api/service
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/service
hints:
  - 'Implement `ts.LanguageServiceHost`: `getScriptFileNames`, `getScriptVersion` (a constant is fine here), `getScriptSnapshot` via `ts.ScriptSnapshot.fromString`, `getCompilationSettings` returning `{ strict: true }`, and `getDefaultLibFileName: (o) => ts.getDefaultLibFilePath(o)`; forward the rest to `ts.sys`.'
  - 'Hover: `service.getQuickInfoAtPosition("main.ts", code.indexOf("title"))`, then `ts.displayPartsToString(info.displayParts)`.'
  - 'Diagnostics: loop `service.getSemanticDiagnostics("main.ts")`, print `d.code` and `ts.flattenDiagnosticMessageText(d.messageText, " ")`.'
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
