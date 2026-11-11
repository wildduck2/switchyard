---
id: walking-the-ast
title: "Walking the AST"
summary: "The compiler turns source text into an abstract syntax tree — one node per construct, each tagged with a `SyntaxKind` — and the whole classic API for reading it is a handful of calls: `createSourceFile` parses a string into a tree, `forEachChild` walks it, and the `isX` type guards tell you what each node is while narrowing its TypeScript type so you can reach `node.name.text` safely; this lesson walks a small file and pulls out every declaration's name."
minutes: 24
objectives:
  - "Parse a string into a `SourceFile` with `createSourceFile`"
  - "Walk the tree with `forEachChild` and recursion"
  - "Identify nodes with the `isX` type guards and read their fields"
  - "Explain how `SyntaxKind` and the guards relate"
sources:
  - title: "Using the Compiler API (TypeScript wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
resources:
  - title: "SyntaxKind enum (TypeScript source)"
    url: https://github.com/microsoft/TypeScript/blob/main/src/compiler/types.ts
    kind: reference
    note: "The full list of node kinds. You rarely read it top to bottom; the AST Viewer shows you the kind of whatever you paste."
  - title: "forEachChild vs. visitEachChild"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API#traversing-the-ast-with-a-little-linter
    kind: article
    note: "forEachChild reads the tree. visitEachChild (next two lessons) rebuilds it. Keep them straight: one walks, one transforms."
---

## Source text becomes a tree

The first thing the compiler does with a file is parse it into an **abstract syntax tree** — a tree of nodes where every construct in the language is a node. `const answer = 42` is a `VariableStatement` node, holding a `VariableDeclarationList`, holding a `VariableDeclaration`, whose `name` is an `Identifier` and whose `initializer` is a `NumericLiteral`. Every node carries a `kind`, a number from the `SyntaxKind` enum, that says what it is. Reading code with the compiler always comes down to walking this tree and asking each node what kind it is.

You do not need a whole `Program` to get a tree. `createSourceFile` parses one string on its own, with no type information and no other files — perfect for reading or rewriting a single file's shape. Here it is pulling every declaration name out of a small file:

```console runnable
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

## Reading the pieces

`createSourceFile` takes four arguments: a file name (any string — it is a label on the node, not a path to read), the source text, a language-version target, and a `setParentNodes` flag. That last `true` makes the parser set each node's `parent` pointer, which you need the moment you want to walk *up* the tree; leave it `false` and `node.parent` is `undefined`. The call returns a `SourceFile`, which is itself a node — the root of the tree.

`forEachChild(node, callback)` calls the callback once for each *direct* child of `node`, and only the real syntax children — it skips punctuation tokens like commas and braces, which is usually what you want. It does not recurse; the recursion here is `walk` calling itself through `forEachChild`, so `walk` reaches every node in the tree depth-first.

The three `isX` calls are the heart of it. `ts.isFunctionDeclaration(node)` returns a boolean, but it is typed as a **type guard** (`node is ts.FunctionDeclaration`), so inside the `if` the compiler knows `node` is a `FunctionDeclaration` and lets you read `node.name` — a field that only exists on that node type. Without the guard, `node` is the wide `ts.Node` type and `node.name` would not type-check. There is one guard per node kind, and the AST Viewer names the exact one for whatever you paste.

Notice `class Box<T>` came through as `class Box` — the guard read `node.name.text`, which is just the identifier, and ignored the type parameter. And `const answer = 40 + 2` matched `isVariableDeclaration`, not a statement guard, because the name lives on the declaration inside the statement, one level down. Walking the tree means knowing which level a thing lives on; the viewer is how you learn that without guessing.

## SyntaxKind and the guards are two views of the same thing

Every guard is a check on `node.kind`. `ts.isIdentifier(node)` is `node.kind === ts.SyntaxKind.Identifier` with the type narrowing attached. You could write the `kind` comparison yourself, and sometimes you do — for kinds without a dedicated guard — but the guards are safer because they narrow the type too. The previous lesson's probe already touched this enum from the native side: `SyntaxKind.CallExpression` was `214`. The numbers are an implementation detail that shifts between versions; never hard-code one. Compare against `ts.SyntaxKind.CallExpression` by name, or use the guard.

```quiz
id: ca-ast-type-guard
question: "Inside `if (ts.isFunctionDeclaration(node)) { ... }`, why can you write `node.name` even though `name` is not a field on the general `ts.Node` type?"
options:
  - text: "`isFunctionDeclaration` is a type guard (`node is ts.FunctionDeclaration`), so inside the `if` the compiler narrows `node` to `FunctionDeclaration`, which has `name`."
    correct: true
  - "`node.name` exists on every node; the guard is only for readability."
  - "The guard copies `node` into a new typed variable behind the scenes."
  - "`createSourceFile` adds a `name` field to every node when it parses."
explain: "The `isX` functions are declared as type predicates. The boolean they return also tells the compiler the node's specific type for the rest of the block, which is what makes `node.name` type-check."
```

```quiz
id: ca-ast-setparent
question: "What does the fourth argument to `createSourceFile` — `setParentNodes` — control?"
options:
  - text: "Whether each node gets its `parent` pointer set, which you need to walk up the tree or ask a node for its enclosing function or class."
    correct: true
  - "Whether the parser reports syntax errors."
  - "Whether the file is treated as a module or a script."
  - "Whether type information is attached to each node."
explain: "With `setParentNodes` false, `node.parent` is `undefined`. Pass `true` whenever you will navigate upward or need a node's context; it costs a little memory and is almost always worth it."
```

```mistakes
- **Expecting `forEachChild` to recurse.** It visits direct children only. You recurse by having your callback call `forEachChild` again, as `walk` does.
- **Hard-coding a `SyntaxKind` number.** `214` means `CallExpression` in one version and could shift in the next. Compare by name or use the guard.
- **Forgetting `setParentNodes: true` and then reading `node.parent`.** It is `undefined` until you ask for it. Pass `true` when you parse.
- **Reaching for `node.getText()` on a `createSourceFile` tree and getting surprised.** It works, but it re-reads from the source string the node remembers; on a detached or synthesized node it can throw. For a name, `node.name.text` is the direct read.
- **Using `forEachChild` to rewrite.** It only reads. Rewriting the tree is `visitEachChild` with the factory, in the next lesson.
```

## Exercise

```task
id: ast-walk-collect-declarations
title: Collect the names of every function and class
goal: |
  Work in `~/lab/the-compiler-api/walk`. Write `names.ts` that parses this
  source string with `createSourceFile`:

  ```
  function alpha() {}
  const beta = 1
  class Gamma {}
  function delta(x: number) { return x }
  ```

  Walk the tree and print, one per line and in source order, the name of every
  `FunctionDeclaration` and `ClassDeclaration` — but not the variable. The
  output must be exactly:

  ```
  alpha
  Gamma
  delta
  ```
folder: /home/learner/lab/the-compiler-api/walk
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/walk
hints:
  - 'Parse with `ts.createSourceFile("src.ts", source, ts.ScriptTarget.Latest, true)`.'
  - 'Recurse with `ts.forEachChild(node, walk)` inside your own `walk` function.'
  - 'Match with `ts.isFunctionDeclaration(node)` and `ts.isClassDeclaration(node)`, guard on `node.name`, and push `node.name.text`.'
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
