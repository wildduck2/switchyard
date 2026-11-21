---
id: the-type-checker
title: "The type checker"
summary: "A bare syntax tree knows the shape of a node but not its type. For the type you need a full `Program`, because a type can depend on any other file. From the program, `getTypeChecker` hands you the same checker that `tsc` uses. Ask it `getTypeAtLocation` for the type of any node, `typeToString` to render a type the way the editor does and `getSignatureFromDeclaration` for the call signature of a function. This lesson reads the inferred types of the declarations in a file."
minutes: 26
objectives:
  - "Explain why type information needs a `Program`, not only a `SourceFile`"
  - "Get the checker with `program.getTypeChecker()`"
  - "Read the type of a node with `getTypeAtLocation` and render it with `typeToString`"
  - "Read the signature of a function with `getSignatureFromDeclaration` and `signatureToString`"
sources:
  - title: "TypeScript wiki: Using the Compiler API, the type checker"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API#using-the-type-checker
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
resources:
  - title: "TypeScript Deep Dive: the checker"
    url: https://basarat.gitbook.io/typescript/overview/checker
    kind: article
    note: "A readable tour of the model of the checker. Symbols name things, types describe them and the checker connects a node to both."
  - title: "TypeScript wiki: Using the Compiler API"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
    kind: reference
    note: "The method names on the checker have been stable for years, and the wiki examples still show how to call them."
---

## Why a tree is not enough

The last lesson parsed a string and read node names with no `Program` at all. That works because a name is right there in the syntax. A *type* is not. The type of `const total = add(2, 3)` depends on what `add` returns. That depends on how `add` is declared, which might be in another file, which might import from a third. Working out a type means resolving every name across the whole compilation, and that is the job of a `Program`. So the checker exists only on a `Program`, and a `SourceFile` from `createSourceFile` has no types attached.

Build the program and ask it for the checker, and the checker tells you the type of any node in it.

```console runnable
$ mkdir -p ~/lab/the-compiler-api/types

$ cd ~/lab/the-compiler-api/types

$ cat > checker.ts <<'EOF'
import ts from "typescript6"

const code = `
export const count = 42
export let total = 42
export function greet(name: string) {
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
    const keyword = stmt.declarationList.flags & ts.NodeFlags.Const ? "const" : "let"
    for (const decl of stmt.declarationList.declarations) {
      const type = checker.getTypeAtLocation(decl)
      console.log(`${keyword} ${decl.name.getText()}: ${checker.typeToString(type)}`)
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
let total: number
function greet: (name: string): string
const user: { id: number; name: string; }
```

The host is the in-memory one from the first lesson. `getSourceFile("mod.ts")` returns the parsed file from the program, and the `!` tells TypeScript that the file is there. The loop visits each top-level statement.

- A `VariableStatement` can declare several variables, so the inner loop goes through its declarations. The `flags` of the declaration list record which keyword declared them, and the script prints `const` when the `Const` flag is set and `let` otherwise.
- A `FunctionDeclaration` with a name goes to the signature branch.

## What the checker told you

Each line is the checker doing real inference.

- `const count: 42` is the literal type `42` and not `number`. A `const` binding of a literal keeps the literal type, which is the same narrow type that an editor shows when you hover a `const`.
- `let total: number` is the same value declared with `let`. A `let` can be reassigned, so the checker widens its type to `number`.
- `function greet: (name: string): string` is the full call signature. `getSignatureFromDeclaration` returned a `Signature` object with the parameters and the return type resolved, and `signatureToString` printed it. `greet` has no return annotation, so the checker inferred `string` from the body, `"hi " + name`.
- `const user: { id: number; name: string; }` is the inferred type of the object literal, with the type of each property worked out. `name` is `string` and not the literal `"ada"`, because a property of a mutable object literal widens.

The checker made every one of these decisions with the same rules that produce your red squiggles.

## The method families

The checker has a large surface, but these five methods are the ones that you reach for first.

- `getTypeAtLocation(node)` returns the `Type` of a node, such as a declaration, an expression or a name.
- `typeToString(type)` renders that `Type` as the string that you would write.
- `getSymbolAtLocation(node)` returns the `Symbol` that a name refers to, which is the identity of its declaration.
- `getSignatureFromDeclaration(fn)` returns the call `Signature` of a declaration that acts like a function.
- `signatureToString(sig)` renders that `Signature` as its parameters and return type.

A *type* describes the shape of a value, such as `string`, `42` or `{ id: number }`. A *symbol* is the named thing that a reference points at. The `greet` that you call and the `greet` that you declared share one symbol, and that is how go to definition works. `getTypeAtLocation` is the workhorse of this lesson. `getSymbolAtLocation` is where editor features such as rename and find references start, and the codemod at the end of this module uses it to rename one function and nothing else. The `typeToString` and `signatureToString` methods exist because a `Type` is an opaque object, and the only honest way to show it is to ask the checker to render it.

```quiz
id: ca-checker-needs-program
question: "You parsed a file with `createSourceFile` and want the type of a variable in it, but there is no `getTypeAtLocation` to call. Why?"
options:
  - text: "`getTypeAtLocation` lives on the checker, and the checker comes from a `Program`, because a lone `SourceFile` has no type information"
    correct: true
  - "`getTypeAtLocation` was removed in TypeScript 6, because `node.type` replaced it"
  - "`createSourceFile` needs a `{ types: true }` option, because types are off by default"
  - "Types are available only after you emit the program to JavaScript, because emit runs the checker"
explain: "Resolving a type can span the whole compilation, so types exist on a `Program` and not on a standalone parsed file. Build a `Program` and call `program.getTypeChecker()`."
```

```quiz
id: ca-checker-literal
question: "The checker reported `const count: 42` and not `const count: number`. Why the literal type?"
options:
  - text: "A `const` binding initialized to a literal keeps that literal type, because it can never be reassigned, and the `let` in the demo widened to `number`"
    correct: true
  - "`typeToString` always prints the initial value, because it reads the initializer"
  - "`strict: true` turns every number into a literal type, because strict mode narrows numbers"
  - "The checker could not resolve `number`, because the lib files were missing"
explain: "A `const` with a literal initializer is inferred as the literal type, the same narrowing that you see on hover in an editor. `let total = 42` widened to the base type, `number`."
```

```mistakes
- **Calling `getTypeChecker` on a `createSourceFile` tree.** There is no program there. Build one with `createProgram` and get the checker from it.
- **Printing a `Type` object directly.** It is opaque. `String(type)` gives `[object Object]`, and `console.log` dumps its internal fields. Render it with `checker.typeToString(type)`.
- **Passing the wrong node to `getTypeAtLocation`.** The type of a `VariableDeclaration` is the type of the variable, and the type of its `name` identifier is the same. The whole `VariableStatement` is not an expression, and the checker answers `any` for it. When in doubt, check the kind of the node in the AST Viewer.
- **Rebuilding the program for every query.** `createProgram` is the expensive call. Build the program once and reuse its checker for every lookup.
- **Expecting `getSymbolAtLocation` to return something for every node.** It returns `undefined` for a node that does not name anything, such as the literal `42`. Check the result before you use it.
```

## Practice

```task
id: checker-read-inferred-types
title: Print the inferred type of each exported constant
goal: |
  Work in `~/lab/the-compiler-api/checker`. Write `types.ts` that builds a
  `Program` in memory from one file, `data.ts`, whose contents are three
  lines, `export const id = 7`, `export const label = "ready"` and
  `export const flags = { live: true }`.

  Using the type checker, print one line for each `const`, in source
  order, as `name => type`, where the type is what `typeToString`
  renders.

  The first check looks for `getTypeChecker` in `types.ts` and expects
  `ok`. The second runs `tsx types.ts` and expects three lines,
  `id => 7`, `label => "ready"` and `flags => { live: boolean; }`.
folder: /home/learner/lab/the-compiler-api/checker
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/checker
hints:
  - 'Get the checker with `program.getTypeChecker()` and the file with `program.getSourceFile("data.ts")`.'
  - 'Loop over `sf.statements`, keep the ones where `ts.isVariableStatement(stmt)` is true and loop over `stmt.declarationList.declarations`.'
  - 'The type of each declaration is `checker.typeToString(checker.getTypeAtLocation(decl))`, and its name is `decl.name.getText()`.'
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
