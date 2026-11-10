---
id: transformers
title: "Transformers"
summary: "Reading the tree is half the API; the other half rewrites it — a transformer is a function the compiler runs over the AST, and you build the new nodes with `ts.factory`, replace a node's children with `visitEachChild`, and swap a node out by returning a different one from the visitor, then `ts.transform` runs it and `createPrinter` turns the rebuilt tree back into source text; this lesson writes a transformer that renames an identifier and prints the result."
minutes: 26
objectives:
  - "Write a `TransformerFactory` with a recursive `visitor`"
  - "Replace a node by returning a new one from the visitor"
  - "Build replacement nodes with `ts.factory`"
  - "Run a transform with `ts.transform` and print it with `createPrinter`"
sources:
  - title: "Using the Compiler API (TypeScript wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "TypeScript AST Viewer"
    url: https://ts-ast-viewer.com/
resources:
  - title: "TypeScript Transformer Handbook"
    url: https://github.com/itsdouges/typescript-transformer-handbook
    kind: docs
    note: "The most complete guide to writing transformers. Long, but the visitor and factory sections are exactly this lesson in more depth."
  - title: "ts.factory API notes"
    url: https://github.com/microsoft/TypeScript/pull/35282
    kind: reference
    note: "Background on why node creation moved to `ts.factory`. You create with `factory.createX` and update with `factory.updateX`."
---

## Rewriting instead of reading

`forEachChild` walked the tree and read it. To *change* code you build a new tree, because the compiler's nodes are meant to be treated as immutable — you do not edit a node in place, you return a replacement. The machinery is three pieces: a **visitor**, a function called on each node that returns the node to keep (itself) or a new node to put in its place; **`visitEachChild`**, which rebuilds a node with its children run through the visitor; and **`ts.factory`**, the set of `createX` builders that make new nodes. A **`TransformerFactory`** ties them together, and `ts.transform` runs it.

Here is a transformer that renames every identifier `add` to `sum`, run over a small file. It prints the source before and after so you can see exactly what changed:

```console runnable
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

Both `add`s became `sum` — the one in the function's name and the one in the call. And the printer normalised the formatting: two-space indent became four, and the missing semicolons came back. That is the thing to understand about this API before you reach for it.

## The printer rebuilds formatting from scratch

The output is not the input with three characters swapped. `ts.transform` produced a new tree, and `createPrinter().printFile` serialised that tree back to text using its own rules — four-space indent, semicolons, its own spacing. It does **not** preserve your original whitespace, because the tree it is printing does not contain whitespace; whitespace is not part of the AST. So a transform-and-print round trip reformats the whole file.

That is fine when you own the formatting anyway (you run a formatter afterwards, see [[linting-and-formatting]]), and it is the simplest way to emit changed code. But it is why tools that must preserve a file's exact formatting — most codemods people ship — do not print the whole tree. They compute the text span of just the node that changed and splice new text into the original string, leaving every other byte untouched. The last lesson of this module builds the whole-file-print version because it is clearest; a production codemod would do the surgical splice. Know which one you are doing.

## Reading the transformer

The `renameAddToSum` factory is a function that the compiler calls with a `context` and returns the actual transform — a function from the root node to the new root. Inside, `visit` is the visitor:

- When `visit` sees an `Identifier` whose text is `"add"`, it returns a brand-new identifier from `ts.factory.createIdentifier("sum")`. Returning a different node is how you replace one.
- For every other node, it returns `ts.visitEachChild(node, visit, context)` — "keep this node, but rebuild its children by running each through `visit`". This is what carries the visitor down into the tree; without it, you would only ever see the top node.

`ts.factory` is where all node construction lives. `createIdentifier`, `createCallExpression`, `createStringLiteral`, and a `createX` for every node kind, plus an `updateX` for each that makes a copy with some fields changed while keeping the node's position info. You never write `{ kind: ..., text: ... }` by hand; the factory sets up the internal fields correctly.

`ts.transform(sf, [renameAddToSum])` runs the list of transformers over the file and returns a `TransformationResult`, whose `transformed[0]` is the new `SourceFile`. `createPrinter()` makes a printer, `printFile` renders the tree to a string, and `result.dispose()` releases the transform's resources — call it when you are done.

```quiz
id: ca-transform-printer
question: "After a transform-and-print round trip, your two-space-indented file came back four-space-indented with semicolons added, even on lines you did not touch. Why?"
options:
  - text: "Whitespace is not part of the AST, so the printer re-serialises the whole tree with its own formatting rules. To preserve formatting you splice new text for only the changed node instead of printing the tree."
    correct: true
  - "`createPrinter` has a bug; pass `{ preserveFormat: true }` to fix it."
  - "The transformer changed the indentation on purpose."
  - "`ts.transform` reformats the file before running the visitor."
explain: "The printer builds text from the tree, and the tree has no whitespace in it, so it uses its own style throughout. Formatting-preserving codemods replace only the changed span in the original source string."
```

```quiz
id: ca-transform-visiteachchild
question: "In the visitor, what does returning `ts.visitEachChild(node, visit, context)` for the non-matching case accomplish?"
options:
  - text: "It keeps `node` but rebuilds its children with the visitor applied, so the visitor reaches the whole subtree; without it the visitor would only see the top node."
    correct: true
  - "It deletes the node's children."
  - "It stops the traversal at `node`."
  - "It converts `node` to text immediately."
explain: "`visitEachChild` is the recursion for transforms. It returns the node with each child passed through `visit`, carrying the rewrite down into the tree. Omitting it means the visitor never descends."
```

```mistakes
- **Mutating a node's fields in place.** Nodes are treated as immutable. Build a replacement with `ts.factory` and return it from the visitor.
- **Forgetting `visitEachChild` in the default case.** Return it for nodes you are not replacing, or the visitor never descends and your transform touches only the root.
- **Expecting the printer to preserve your formatting.** It will not. Print the whole tree only when you are happy to reformat; otherwise splice the changed span into the original text.
- **Constructing nodes with object literals.** `{ kind: ts.SyntaxKind.Identifier, text: "sum" }` is missing internal fields the compiler needs. Use `ts.factory.createIdentifier`.
- **Skipping `result.dispose()`.** The transformation result holds resources. Dispose it once you have read `transformed[0]`.
```

## Exercise

```task
id: transform-rename-identifier
title: Write a transformer that renames a function
goal: |
  Work in `~/lab/the-compiler-api/transform`. Write `rename.ts` that parses this
  source with `createSourceFile`:

  ```
  function oldName(x: number) {
    return x + 1
  }
  export const r = oldName(41)
  ```

  Write a `TransformerFactory` that renames every identifier `oldName` to
  `newName`, run it with `ts.transform`, print the result with `createPrinter`,
  and log the printed, trimmed output. It must be exactly:

  ```
  function newName(x: number) {
      return x + 1;
  }
  export const r = newName(41);
  ```
folder: /home/learner/lab/the-compiler-api/transform
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/transform
hints:
  - 'The visitor: `if (ts.isIdentifier(node) && node.text === "oldName") return ts.factory.createIdentifier("newName")`.'
  - 'For every other node return `ts.visitEachChild(node, visit, context)`, and return `ts.visitNode(root, visit)` from the transform.'
  - 'Run it: `const result = ts.transform(sf, [factory])`, then `ts.createPrinter().printFile(result.transformed[0])`. Call `result.dispose()` and `.trimEnd()` the output.'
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
