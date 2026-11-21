---
id: walking-the-ast
title: "Walking the AST"
summary: "The compiler turns source text into an abstract syntax tree, with one node for each construct and a `SyntaxKind` tag on every node. The classic API for reading that tree is a handful of calls. `createSourceFile` parses a string into a tree, and `forEachChild` walks it. The `isX` type guards tell you what each node is, and they narrow its TypeScript type, so that you can reach `node.name.text` safely. This lesson walks a small file and pulls out the name of every declaration."
minutes: 24
objectives:
  - "Parse a string into a `SourceFile` with `createSourceFile`"
  - "Walk the tree with `forEachChild` and recursion"
  - "Identify nodes with the `isX` type guards and read their fields"
  - "Explain how `SyntaxKind` and the guards relate, and why the kind numbers are not stable"
sources:
  - title: "TypeScript wiki: Using the Compiler API"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
resources:
  - title: "The SyntaxKind enum in the TypeScript source"
    url: https://github.com/microsoft/TypeScript/blob/main/src/compiler/types.ts
    kind: reference
    note: "The full list of node kinds. You rarely read it from top to bottom, because the AST Viewer shows the kind of whatever you paste."
  - title: "TypeScript wiki: a little linter with forEachChild"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API#traversing-the-ast-with-a-little-linter
    kind: article
    note: "`forEachChild` reads the tree. `visitEachChild`, which the transformers lesson of this module uses, rebuilds it. One walks and the other transforms."
---

## Source text becomes a tree

The first thing that the compiler does with a file is parse it into an *abstract syntax tree*, a tree of nodes in which every construct of the language is a node. `const answer = 42` is a `VariableStatement` node. It holds a `VariableDeclarationList`, which holds a `VariableDeclaration`. The `name` of that declaration is an `Identifier`, and its `initializer` is a `NumericLiteral`. Every node carries a `kind`, a number from the `SyntaxKind` enum that says what the node is. Reading code with the compiler always comes down to walking this tree and asking each node what kind it is.

You do not need a whole `Program` to get a tree. `createSourceFile` parses one string on its own, with no type information and no other files. That is the right tool for reading or rewriting the shape of a single file. `walk.ts` uses it to pull every declaration name out of a small file.

```console runnable
$ mkdir -p ~/lab/the-compiler-api/ast

$ cd ~/lab/the-compiler-api/ast

$ cat > walk.ts <<'EOF'
import ts from "typescript6"

const source = `
const answer = 40 + 2
function greet(name: string) {
  return "hi " + name
}
class Box<T> { value: T }
`

const sf = ts.createSourceFile("demo.ts", source, ts.ScriptTarget.Latest, true)

const names: string[] = []
function walk(node: ts.Node): void {
  if (ts.isFunctionDeclaration(node) && node.name) {
    names.push("function " + node.name.text)
  }
  if (ts.isClassDeclaration(node) && node.name) {
    names.push("class " + node.name.text)
  }
  if (ts.isVariableDeclaration(node) && ts.isIdentifier(node.name)) {
    names.push("const " + node.name.text)
  }
  ts.forEachChild(node, walk)
}
walk(sf)

console.log(names.join("\n"))
EOF

$ tsx walk.ts
const answer
function greet
class Box
```

The three names come out in source order, because the walk visits the nodes depth first, from the top of the file down.

## Reading the pieces

`createSourceFile` takes four arguments.

- A file name. It is any string, because it labels the tree and is never read from disk.
- The source text.
- A target language version, here `ts.ScriptTarget.Latest`.
- The `setParentNodes` flag. With `true`, the parser sets the `parent` pointer of each node, which you need as soon as you want to walk up the tree. With `false`, `node.parent` is `undefined`.

The call returns a `SourceFile`, which is itself a node, the root of the tree.

`forEachChild(node, callback)` calls the callback once for each direct child of `node`. It visits only the real syntax children and skips punctuation tokens such as commas and braces, which is usually what you want. It does not recurse on its own. The recursion here is `walk` calling itself through `forEachChild`, so `walk` reaches every node in the tree.

The three `isX` calls are the heart of the script. `ts.isFunctionDeclaration(node)` returns a boolean, but it is typed as a *type guard*, `node is ts.FunctionDeclaration`. Inside the `if`, the compiler knows that `node` is a `FunctionDeclaration` and lets you read `node.name`, a field that only that node type has. Without the guard, `node` has the wide `ts.Node` type, and `node.name` does not type-check. There is one guard for each node kind. The AST Viewer shows the kind of whatever you paste, and the guard is `is` followed by that kind.

Two details in the output show the levels of the tree.

- `class Box<T>` came through as `class Box`, because the guard read `node.name.text`, which is the identifier alone, without the type parameter.
- `const answer = 40 + 2` matched `isVariableDeclaration` and not a guard for the statement, because the name lives on the declaration inside the statement, one level down.

Walking the tree means knowing which level a thing lives on, and the viewer is how you learn that without guessing.

## SyntaxKind and the guards are two views of the same thing

Every guard is a check on `node.kind`. `ts.isIdentifier(node)` is `node.kind === ts.SyntaxKind.Identifier` with the type narrowing attached. You can write the `kind` comparison yourself, and you sometimes do for a kind that has no guard of its own. The guards are safer, because they narrow the type too.

The numbers behind the enum are an implementation detail. `kinds.ts` prints two of them from the classic API and from the native one that the last lesson probed.

```console runnable
$ cat > kinds.ts <<'EOF'
import ts from "typescript6"
import { SyntaxKind as NativeKind } from "typescript/unstable/ast"

console.log("typescript6 CallExpression:", ts.SyntaxKind.CallExpression)
console.log("native      CallExpression:", NativeKind.CallExpression)
console.log("typescript6 Identifier:", ts.SyntaxKind.Identifier)
console.log("native      Identifier:", NativeKind.Identifier)
EOF

$ tsx kinds.ts
typescript6 CallExpression: 214
native      CallExpression: 214
typescript6 Identifier: 80
native      Identifier: 79
```

`CallExpression` is `214` in both, but `Identifier` is `80` in TypeScript 6 and `79` in the native compiler. A check written as `node.kind === 80` would find identifiers with one compiler and miss them with the other. Never hard-code a kind number. Compare against `ts.SyntaxKind.Identifier` by name, or use the guard.

```quiz
id: ca-ast-type-guard
question: "Inside `if (ts.isFunctionDeclaration(node)) { ... }`, why can you write `node.name` when `name` is not a field of the general `ts.Node` type?"
options:
  - text: "`isFunctionDeclaration` is a type guard, `node is ts.FunctionDeclaration`, because the compiler then narrows `node` to `FunctionDeclaration` inside the `if`, and that type has `name`"
    correct: true
  - "`node.name` exists on every node, because the guard is only there for readability"
  - "The guard copies `node` into a new typed variable, because narrowing needs a fresh variable"
  - "`createSourceFile` adds a `name` field to every node, because the parser fills in names"
explain: "The `isX` functions are declared as type predicates. The boolean that one returns also tells the compiler the specific type of the node for the rest of the block, which is what makes `node.name` type-check."
```

```quiz
id: ca-ast-setparent
question: "What does the fourth argument of `createSourceFile`, `setParentNodes`, control?"
options:
  - text: "Whether each node gets its `parent` pointer, because you need that pointer to walk up the tree or to ask a node for its enclosing function or class"
    correct: true
  - "Whether the parser reports syntax errors, because errors need parent nodes"
  - "Whether the file is treated as a module or a script, because a module has a parent"
  - "Whether type information is attached to each node, because types live on the parents"
explain: "With `setParentNodes` set to `false`, `node.parent` is `undefined`. Pass `true` whenever you will navigate upward or need the context of a node. It costs a little memory and is almost always worth it."
```

```mistakes
- **Expecting `forEachChild` to recurse.** It visits the direct children only. You recurse by having your callback call `forEachChild` again, as `walk` does.
- **Hard-coding a `SyntaxKind` number.** `Identifier` is `80` in TypeScript 6 and `79` in the native compiler. Compare by name or use the guard.
- **Forgetting `setParentNodes` and then reading `node.parent`.** It is `undefined` until you ask for it. Pass `true` when you parse.
- **Calling `node.getText()` on a tree without parent pointers.** `getText` walks up the parents to find the source file, so on a tree parsed with `setParentNodes` set to `false` it throws `Cannot read properties of undefined (reading 'text')`. Pass the source file, as in `node.getText(sf)`. For a name, `node.name.text` is the direct read and needs neither.
- **Using `forEachChild` to rewrite.** It only reads. Rewriting the tree takes `visitEachChild` and the factory, which the transformers lesson of this module covers.
```

## Practice

```task
id: ast-walk-collect-declarations
title: Collect the names of every function and class
goal: |
  Work in `~/lab/the-compiler-api/walk`. Write `names.ts` that parses a
  source string with `createSourceFile`. The string holds four lines,
  `function alpha() {}`, `const beta = 1`, `class Gamma {}` and
  `function delta(x: number) { return x }`.

  Walk the tree and print the name of every `FunctionDeclaration` and
  every `ClassDeclaration`, one per line and in source order. Leave out
  the variable.

  The first check looks for `createSourceFile` in `names.ts` and expects
  `ok`. The second runs `tsx names.ts` and expects `alpha`, `Gamma` and
  `delta` on three lines.
folder: /home/learner/lab/the-compiler-api/walk
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/walk
hints:
  - 'Parse with `ts.createSourceFile("src.ts", source, ts.ScriptTarget.Latest, true)`.'
  - 'Recurse with `ts.forEachChild(node, walk)` inside your own `walk` function.'
  - 'Match with `ts.isFunctionDeclaration(node)` and `ts.isClassDeclaration(node)`, check that `node.name` is set and push `node.name.text`.'
checks:
  - name: It parses with the classic API
    run: cd /home/learner/lab/the-compiler-api/walk && grep -q 'createSourceFile' names.ts && echo ok
    expect: ok
  - name: It prints the three declaration names in order, without the variable
    run: cd /home/learner/lab/the-compiler-api/walk && tsx names.ts
    expect: |
      alpha
      Gamma
      delta
solution: |
  mkdir -p ~/lab/the-compiler-api/walk
  cd ~/lab/the-compiler-api/walk
  cat > names.ts <<'EOF'
  import ts from "typescript6"

  const source = `
  function alpha() {}
  const beta = 1
  class Gamma {}
  function delta(x: number) { return x }
  `

  const sf = ts.createSourceFile("src.ts", source, ts.ScriptTarget.Latest, true)

  const names: string[] = []
  function walk(node: ts.Node): void {
    if (ts.isFunctionDeclaration(node) && node.name) names.push(node.name.text)
    if (ts.isClassDeclaration(node) && node.name) names.push(node.name.text)
    ts.forEachChild(node, walk)
  }
  walk(sf)

  console.log(names.join("\n"))
  EOF
  tsx names.ts
```
