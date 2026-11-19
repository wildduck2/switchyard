---
id: transformers
title: "Transformers"
summary: "Reading the tree is half of the API, and the other half rewrites it. A transformer is a function that the compiler runs over the AST. You build new nodes with `ts.factory`, rebuild the children of a node with `visitEachChild` and swap a node out by returning a different one from the visitor. `ts.transform` runs the transformer, and `createPrinter` turns the rebuilt tree back into source text. This lesson writes a transformer that renames an identifier and prints the result."
minutes: 26
objectives:
  - "Write a `TransformerFactory` with a recursive `visitor`"
  - "Replace a node by returning a new one from the visitor"
  - "Build replacement nodes with `ts.factory`"
  - "Run a transform with `ts.transform` and print it with `createPrinter`"
sources:
  - title: "TypeScript wiki: Using the Compiler API"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
resources:
  - title: "TypeScript Transformer Handbook"
    url: https://github.com/itsdouges/typescript-transformer-handbook
    kind: docs
    note: "The most complete guide to writing transformers. It is long, but its sections on visitors and the factory cover this lesson in more depth."
  - title: "TypeScript pull request 35282: the node factory"
    url: https://github.com/microsoft/TypeScript/pull/35282
    kind: reference
    note: "Background on why node creation moved to `ts.factory`. You create a node with `factory.createX` and copy one with changes with `factory.updateX`."
---

## Rewriting instead of reading

`forEachChild` walked the tree and read it. To change code you build a new tree, because the nodes of the compiler are meant to be treated as immutable. You do not edit a node in place. You return a replacement. The machinery has three pieces.

- A *visitor* is a function called on each node. It returns the node to keep it, or a new node to put in its place.
- `visitEachChild` rebuilds a node with each of its children run through the visitor.
- `ts.factory` is the set of `createX` builders that make new nodes.

A *transformer factory* ties them together, and `ts.transform` runs it. `transform.ts` renames every identifier `add` to `sum` in a small file and prints the source before and after.

```console runnable
$ mkdir -p ~/lab/the-compiler-api/rename

$ cd ~/lab/the-compiler-api/rename

$ cat > transform.ts <<'EOF'
import ts from "typescript6"

const before = `function add(a: number, b: number) {\n  return a + b\n}\nexport const total = add(2, 3)\n`

const sf = ts.createSourceFile("calc.ts", before, ts.ScriptTarget.Latest, true)

// A transformer factory: rename every identifier `add` to `sum`.
const renameAddToSum: ts.TransformerFactory<ts.SourceFile> = (context) => {
  return (root) => {
    const visit: ts.Visitor = (node) => {
      if (ts.isIdentifier(node) && node.text === "add") {
        return ts.factory.createIdentifier("sum")
      }
      return ts.visitEachChild(node, visit, context)
    }
    return ts.visitNode(root, visit) as ts.SourceFile
  }
}

const result = ts.transform(sf, [renameAddToSum])
const printer = ts.createPrinter()
const after = printer.printFile(result.transformed[0])
result.dispose()

console.log("--- before ---")
console.log(before.trimEnd())
console.log("--- after ---")
console.log(after.trimEnd())
EOF

$ tsx transform.ts
--- before ---
function add(a: number, b: number) {
  return a + b
}
export const total = add(2, 3)
--- after ---
function sum(a: number, b: number) {
    return a + b;
}
export const total = sum(2, 3);
```

Both identifiers named `add` became `sum`, the name of the function and the name in the call. The printer also changed the formatting. The two-space indent became four spaces, and the `return` and the `export const` statements now end with semicolons, although the source had none. That is the thing to understand about this API before you reach for it.

## The printer rebuilds formatting from scratch

The output is not the input with three characters swapped. `ts.transform` produced a new tree, and `createPrinter().printFile` turned that tree back into text with its own rules, a four-space indent, semicolons and its own spacing. It does not keep your original whitespace, because whitespace is not part of the AST. So a round trip through a transform and the printer reformats the whole file.

That is fine when you own the formatting anyway, for example when you run a formatter afterwards, as [[linting-and-formatting]] shows. It is also the simplest way to emit changed code. But it is why tools that must keep the exact formatting of a file do not print the whole tree. Most codemods that people ship work out the text span of the node that changed and splice new text into the original string, which leaves every other byte untouched. The last lesson of this module prints the whole file, because that version is the clearest, and it explains the splice. Know which of the two you are doing.

## Reading the transformer

`renameAddToSum` is a function that the compiler calls with a `context`. It returns the actual transform, a function from the root node to the new root. Inside it, `visit` is the visitor.

- When `visit` sees an `Identifier` whose text is `"add"`, it returns a new identifier from `ts.factory.createIdentifier("sum")`. Returning a different node is how you replace one.
- For every other node, it returns `ts.visitEachChild(node, visit, context)`. That keeps the node but rebuilds its children by running each one through `visit`. This call carries the visitor down into the tree. Without it, the visitor would see only the root.
- `ts.visitNode(root, visit)` starts the walk at the root. Its return type is `Node | undefined`, because a visitor may replace a node with any node or remove it. The transform must return a `SourceFile`, so `as ts.SourceFile` asserts that the root stays one. Without the cast, `tsc` rejects the factory with TS2322.

`ts.factory` is where all node construction lives. It has `createIdentifier`, `createCallExpression`, `createStringLiteral` and a `createX` for every node kind. It also has an `updateX` for each kind that copies a node with some fields changed and keeps its position in the source. You never write `{ kind: ..., text: ... }` by hand, because the factory sets up the internal fields correctly.

The last four steps run the transform and print it.

- `ts.transform(sf, [renameAddToSum])` runs the list of transformers over the file and returns a `TransformationResult`.
- `result.transformed[0]` is the new `SourceFile`.
- `createPrinter()` makes a printer, and `printFile` renders the tree to a string.
- `result.dispose()` releases the resources of the transform. Call it when you are done with the result.

```quiz
id: ca-transform-printer
question: "After a round trip through a transform and the printer, your file with a two-space indent came back with a four-space indent and semicolons, even on lines that you did not touch. Why?"
options:
  - text: "Whitespace is not part of the AST, so the printer writes the whole tree with its own formatting rules, because the tree it prints has no record of your spacing"
    correct: true
  - "`createPrinter` has a bug, because a `{ preserveFormat: true }` option would fix it"
  - "The transformer changed the indentation on purpose, because a visitor rewrites every node"
  - "`ts.transform` reformats the file before it runs the visitor, because it parses the text again"
explain: "The printer builds text from the tree, and the tree has no whitespace in it, so the printer uses its own style throughout. Codemods that keep the formatting replace only the changed span in the original source."
```

```quiz
id: ca-transform-visiteachchild
question: "In the visitor, what does returning `ts.visitEachChild(node, visit, context)` for a node that does not match accomplish?"
options:
  - text: "It keeps `node` but rebuilds its children with the visitor applied, because that is how the visitor reaches the whole subtree"
    correct: true
  - "It deletes the children of the node, because the visitor replaces them"
  - "It stops the traversal at `node`, because the visitor is done with it"
  - "It turns `node` into text at once, because the printer needs it"
explain: "`visitEachChild` is the recursion for transforms. It returns the node with each child passed through `visit`, which carries the rewrite down into the tree. Leave it out and the visitor never descends."
```

```mistakes
- **Mutating the fields of a node in place.** Nodes are treated as immutable. Build a replacement with `ts.factory` and return it from the visitor.
- **Forgetting `visitEachChild` for the nodes that you do not replace.** Return it for every other node, or the visitor never descends and your transform touches only the root.
- **Expecting the printer to keep your formatting.** It does not. Print the whole tree only when you are happy to reformat, and otherwise splice the changed span into the original text.
- **Building nodes with object literals.** `{ kind: ts.SyntaxKind.Identifier, text: "sum" }` lacks internal fields that the compiler needs. Use `ts.factory.createIdentifier`.
- **Skipping `result.dispose()`.** The transformation result holds resources. Dispose of it once you have read `transformed[0]`.
```

## Practice

```task
id: transform-rename-identifier
title: Write a transformer that renames a function
goal: |
  Work in `~/lab/the-compiler-api/transform`. Write `rename.ts` that
  parses a source string with `createSourceFile`. The string holds four
  lines, `function oldName(x: number) {`, `  return x + 1`, `}` and
  `export const r = oldName(41)`.

  Write a `TransformerFactory` that renames every identifier `oldName` to
  `newName`. Run it with `ts.transform`, print the result with
  `createPrinter` and log the printed output with `.trimEnd()`.

  The first check looks for `factory.createIdentifier` in `rename.ts` and
  expects `ok`. The second runs `tsx rename.ts` and expects the source in
  the style of the printer. `oldName` becomes `newName` in both places,
  the `return` line gets a four-space indent and a semicolon, and the
  last line ends with a semicolon too.
folder: /home/learner/lab/the-compiler-api/transform
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/transform
hints:
  - 'In the visitor, `if (ts.isIdentifier(node) && node.text === "oldName") return ts.factory.createIdentifier("newName")` replaces the name.'
  - 'For every other node return `ts.visitEachChild(node, visit, context)`, and return `ts.visitNode(root, visit)` from the transform.'
  - 'Run it with `const result = ts.transform(sf, [factory])` and print it with `ts.createPrinter().printFile(result.transformed[0])`. Call `result.dispose()`, then log the output with `.trimEnd()`.'
checks:
  - name: It builds the replacement with the factory
    run: cd /home/learner/lab/the-compiler-api/transform && grep -q 'factory.createIdentifier' rename.ts && echo ok
    expect: ok
  - name: It prints the renamed, reprinted source
    run: cd /home/learner/lab/the-compiler-api/transform && tsx rename.ts
    expect: |
      function newName(x: number) {
          return x + 1;
      }
      export const r = newName(41);
solution: |
  mkdir -p ~/lab/the-compiler-api/transform
  cd ~/lab/the-compiler-api/transform
  cat > rename.ts <<'EOF'
  import ts from "typescript6"

  const before = `function oldName(x: number) {\n  return x + 1\n}\nexport const r = oldName(41)\n`
  const sf = ts.createSourceFile("src.ts", before, ts.ScriptTarget.Latest, true)

  const rename: ts.TransformerFactory<ts.SourceFile> = (context) => (root) => {
    const visit: ts.Visitor = (node) => {
      if (ts.isIdentifier(node) && node.text === "oldName") {
        return ts.factory.createIdentifier("newName")
      }
      return ts.visitEachChild(node, visit, context)
    }
    return ts.visitNode(root, visit) as ts.SourceFile
  }

  const result = ts.transform(sf, [rename])
  const after = ts.createPrinter().printFile(result.transformed[0])
  result.dispose()

  console.log(after.trimEnd())
  EOF
  tsx rename.ts
```
