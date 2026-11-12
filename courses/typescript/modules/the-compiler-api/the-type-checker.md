---
id: the-type-checker
title: "The type checker"
summary: "A bare syntax tree knows a node's shape but not its type — for that you need a full `Program`, because a type can depend on any other file, and from it `getTypeChecker` hands you the same checker `tsc` uses: ask it `getTypeAtLocation` for the type of any node, `typeToString` to render a type the way the editor does, and `getSignatureFromDeclaration` for a function's call signature; this lesson reads the inferred types of a file's declarations."
minutes: 26
objectives:
  - "Explain why type information needs a `Program`, not just a `SourceFile`"
  - "Get the checker with `program.getTypeChecker()`"
  - "Read a node's type with `getTypeAtLocation` and render it with `typeToString`"
  - "Read a function's signature with `getSignatureFromDeclaration` and `signatureToString`"
sources:
  - title: "Using the Compiler API — Type Checker (TypeScript wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API#using-the-type-checker
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
resources:
  - title: "Symbols and types (TypeScript Deep Dive)"
    url: https://basarat.gitbook.io/typescript/overview/checker
    kind: article
    note: "A readable tour of the checker's model: symbols name things, types describe them, and the checker connects a node to both."
  - title: "TypeChecker API (older but still accurate reference)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
    kind: reference
    note: "The method names on the checker have been stable for years; this is where to look them up."
---

## Why a tree is not enough

The last lesson parsed a string and read node names with no `Program` at all. That works because a name is right there in the syntax. A **type** is not. The type of `const total = add(2, 3)` depends on what `add` returns, which depends on how `add` is declared, which might be in another file, which might import from a third. Working out a type means resolving every name across the whole compilation — exactly the job a `Program` does. So the checker only exists on a `Program`, and a `SourceFile` you got from `createSourceFile` has no types attached.

Build the program, ask it for the checker, and the checker will tell you the type of any node in it:

```console runnable
$ cat > checker.ts <<'EOF'
import ts from "typescript6"

const code = `
export const count = 42
export function greet(name: string): string {
  return "hi " + name
}
export const user = { id: 1, name: "ada" }
`

const files: Record<string, string> = { "mod.ts": code }
const host = ts.createCompilerHost({})
const original = host.readFile
host.readFile = (name) => (name in files ? files[name] : original.call(host, name))
host.fileExists = (name) => name in files || ts.sys.fileExists(name)

const program = ts.createProgram(["mod.ts"], { strict: true, noEmit: true }, host)
const checker = program.getTypeChecker()
const sf = program.getSourceFile("mod.ts")!

for (const stmt of sf.statements) {
  if (ts.isVariableStatement(stmt)) {
    for (const decl of stmt.declarationList.declarations) {
      const type = checker.getTypeAtLocation(decl)
      console.log(`const ${decl.name.getText()}: ${checker.typeToString(type)}`)
    }
  }
  if (ts.isFunctionDeclaration(stmt) && stmt.name) {
    const sig = checker.getSignatureFromDeclaration(stmt)!
    console.log(`function ${stmt.name.text}: ${checker.signatureToString(sig)}`)
  }
}
EOF
$ tsx checker.ts
const count: 42
function greet: (name: string): string
const user: { id: number; name: string; }
```

## What the checker told you

Three answers, each one the checker doing real inference:

`const count: 42` — not `number`, but the literal type `42`. The checker inferred the same narrow type an editor shows when you hover a `const`, because `const` bindings of a literal keep the literal type. If the source had said `let count = 42`, you would have seen `number`. This is the genuine checker, not a guess from the syntax.

`function greet: (name: string): string` — the full call signature, rendered the way you would write it. `getSignatureFromDeclaration` returned a `Signature` object with the parameters and return type resolved, and `signatureToString` printed it. Here the return type was annotated, but drop the `: string` and the checker would infer `string` from the body and print the same thing.

`const user: { id: number; name: string; }` — the object literal's inferred type, with each property's type worked out. Note `name` is `string`, not the literal `"ada"`, because a property of a mutable object literal widens. The checker made every one of these decisions using the same rules that produce your red squiggles.

## The three method families

The checker's surface is large, but the methods divide into a few families, and these are the ones you reach for first:

```text
getTypeAtLocation(node)         → the Type of a node (a declaration, an expression, a name)
typeToString(type)              → that Type rendered as the string you would write
getSymbolAtLocation(node)       → the Symbol a name refers to (its declaration identity)
getSignatureFromDeclaration(fn) → the call Signature of a function-like declaration
signatureToString(sig)          → that Signature rendered as (params): return
```

A **type** describes a value's shape (`string`, `42`, `{ id: number }`). A **symbol** is the named thing a reference points at — the `greet` you call and the `greet` you declared share one symbol, which is how "go to definition" works. `getTypeAtLocation` is the workhorse here; `getSymbolAtLocation` is how editor features like rename and find-references start, and it feeds the language service you meet later in this module. The `*ToString` methods exist because a `Type` is an opaque object — the only honest way to show it is to ask the checker to render it.

```quiz
id: ca-checker-needs-program
question: "You parsed a file with `createSourceFile` and want the type of a variable in it. `getTypeAtLocation` is not available. Why?"
options:
  - text: "`getTypeAtLocation` lives on the checker, and the checker comes from a `Program`. A lone `SourceFile` has no type information; build a `Program` and call `program.getTypeChecker()`."
    correct: true
  - "`getTypeAtLocation` was removed in TypeScript 6; use `node.type` instead."
  - "You must pass `{ types: true }` to `createSourceFile`."
  - "Types are only available after you emit the program to JavaScript."
explain: "Resolving a type can span the whole compilation, so types exist on a `Program`, not on a standalone parsed file. Get the checker from the program."
```

```quiz
id: ca-checker-literal
question: "The checker reported `const count: 42` rather than `const count: number`. Why the literal type?"
options:
  - text: "A `const` binding initialised to a literal keeps that literal type; `let count = 42` would have widened to `number`."
    correct: true
  - "`typeToString` always prints the initial value, not the type."
  - "`strict: true` turns every number into a literal type."
  - "The checker could not resolve `number` and fell back to the literal."
explain: "`const` with a literal initialiser is inferred as the literal type — the same narrowing you see on hover in an editor. `let` widens it to the base type."
```

```mistakes
- **Calling `getTypeChecker` on a `createSourceFile` tree.** There is no program there. Build one with `createProgram` and get the checker from it.
- **Printing a `Type` object directly.** It is opaque and logs as a tangle of internal fields. Render it with `checker.typeToString(type)`.
- **Passing the wrong node to `getTypeAtLocation`.** The type of a `VariableDeclaration` is the variable's type; the type of its `name` identifier is the same here but the type of the whole `VariableStatement` is not what you want. When in doubt, check the node kind in the AST Viewer.
- **Rebuilding the program for every query.** `createProgram` is the expensive call. Build it once, reuse the checker for every lookup.
- **Expecting `getSymbolAtLocation` to return something for every node.** It returns `undefined` for nodes that are not references to a named thing. Guard the result before using it.
```

## Exercise

```task
id: checker-read-inferred-types
title: Print the inferred type of each exported constant
goal: |
  Work in `~/lab/the-compiler-api/checker`. Build an in-memory `Program` from a
  single file `data.ts` with these contents:

  ```
  export const id = 7
  export const label = "ready"
  export const flags = { live: true }
  ```

  Using the type checker, print one line per `const`, in source order, as
  `name => type`, where the type is what `typeToString` renders. The output
  must be exactly:

  ```
  id => 7
  label => "ready"
  flags => { live: boolean; }
  ```
folder: /home/learner/lab/the-compiler-api/checker
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/checker
hints:
  - 'Get the checker with `program.getTypeChecker()` and the file with `program.getSourceFile("data.ts")`.'
  - 'Loop `sf.statements`, keep the `ts.isVariableStatement(stmt)` ones, and loop `stmt.declarationList.declarations`.'
  - 'For each declaration: `checker.typeToString(checker.getTypeAtLocation(decl))`, and the name with `decl.name.getText()`.'
checks:
  - name: It gets the checker from the program
    run: cd /home/learner/lab/the-compiler-api/checker && grep -q 'getTypeChecker' types.ts && echo ok
    expect: ok
  - name: It prints each constant's inferred type
    run: cd /home/learner/lab/the-compiler-api/checker && tsx types.ts
    expect: |
      id => 7
      label => "ready"
      flags => { live: boolean; }
solution: |
  mkdir -p ~/lab/the-compiler-api/checker
  cd ~/lab/the-compiler-api/checker
  cat > types.ts <<'EOF'
  import ts from "typescript6"

  const code = `
  export const id = 7
  export const label = "ready"
  export const flags = { live: true }
  `

  const files: Record<string, string> = { "data.ts": code }
  const host = ts.createCompilerHost({})
  const original = host.readFile
  host.readFile = (name) => (name in files ? files[name] : original.call(host, name))
  host.fileExists = (name) => name in files || ts.sys.fileExists(name)

  const program = ts.createProgram(["data.ts"], { strict: true, noEmit: true }, host)
  const checker = program.getTypeChecker()
  const sf = program.getSourceFile("data.ts")!

  for (const stmt of sf.statements) {
    if (ts.isVariableStatement(stmt)) {
      for (const decl of stmt.declarationList.declarations) {
        const type = checker.typeToString(checker.getTypeAtLocation(decl))
        console.log(`${decl.name.getText()} => ${type}`)
      }
    }
  }
  EOF
  tsx types.ts
```
