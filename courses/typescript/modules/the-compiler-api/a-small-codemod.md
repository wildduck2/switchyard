---
id: a-small-codemod
title: "A small codemod"
summary: "A codemod is an automated edit to source code that understands the code instead of matching text. You now have every piece to build one. Parse each file with `createSourceFile`, run a `ts.factory` transformer that rewrites the nodes you care about, print the result and write it back. This lesson assembles the toolkit into a codemod that renames a function across a small project. It shows how matching by name alone breaks unrelated code, fixes that with the checker and explains why a codemod that ships splices text rather than printing the whole tree."
minutes: 30
objectives:
  - "Assemble parsing, transforming, printing and writing into one codemod"
  - "Run a transform over several files and report what changed"
  - "Use the checker to rename one symbol instead of every identifier with the same name"
  - "Explain why the codemod reformats, and when that is acceptable"
  - "Know when to reach for a codemod instead of a regex or a wrapper library"
sources:
  - title: "TypeScript wiki: Using the Compiler API"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "ts-morph: a wrapper over the compiler API"
    url: https://ts-morph.com/
resources:
  - title: "ts-morph: manipulation"
    url: https://ts-morph.com/manipulation/
    kind: docs
    note: "For real codemods, ts-morph wraps this toolkit and keeps the formatting of the code it does not touch. Build one by hand first, as here, then reach for it."
  - title: "jscodeshift"
    url: https://github.com/facebook/jscodeshift
    kind: reference
    note: "A widely used codemod runner. It has a different API but the same idea of parsing, transforming the tree and printing."
---

## Everything in one script

A *codemod* is a program that edits source code by understanding its structure. A regex that renames `add` to `sum` also hits `address` and the word `add` in a comment. A codemod works on the parsed tree, so it touches identifiers and leaves strings, comments and longer names alone. You have built every piece already. You parsed and read a tree, rewrote one with a transformer and printed it, and asked the checker what a name refers to. A codemod is those pieces run over a set of files, with the result written back to disk.

The project for this lesson has three small files. `orig` keeps a clean copy of them, so that every run can start from the same code.

```console runnable
$ mkdir -p ~/lab/the-compiler-api/codemod-demo/orig ~/lab/the-compiler-api/codemod-demo/src

$ cd ~/lab/the-compiler-api/codemod-demo

$ cat > orig/math.ts <<'EOF'
export function add(a: number, b: number) {
  return a + b
}
EOF

$ cat > orig/use.ts <<'EOF'
import { add } from "./math.ts"
export const total = add(add(1, 2), 3)
EOF

$ cat > orig/cart.ts <<'EOF'
export const cart = new Set<string>()
cart.add("apple")
EOF

$ cp orig/*.ts src/
```

These commands print nothing.

- `math.ts` exports the function `add`.
- `use.ts` imports `add` and calls it twice, once inside the other.
- `cart.ts` keeps a `Set` of item names. Its `cart.add("apple")` is the `add` method of `Set`, which has nothing to do with the function in `math.ts`.

The goal is to rename the function `add` to `sum`. The first codemod renames every identifier `add` to `sum` in the three files.

```console runnable
$ cat > codemod.ts <<'EOF'
import ts from "typescript6"

// Rename every identifier `add` to `sum` in a set of files, in place.
const targets = ["src/math.ts", "src/use.ts", "src/cart.ts"]

let renames = 0
const renameAddToSum: ts.TransformerFactory<ts.SourceFile> = (context) => (root) => {
  const visit: ts.Visitor = (node) => {
    if (ts.isIdentifier(node) && node.text === "add") {
      renames++
      return ts.factory.createIdentifier("sum")
    }
    return ts.visitEachChild(node, visit, context)
  }
  return ts.visitNode(root, visit) as ts.SourceFile
}

const printer = ts.createPrinter()
let changed = 0

for (const file of targets) {
  const text = ts.sys.readFile(file)
  if (text === undefined) {
    console.log("skip, not found: " + file)
    continue
  }
  const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true)
  renames = 0
  const result = ts.transform(sf, [renameAddToSum])
  const out = printer.printFile(result.transformed[0])
  result.dispose()
  if (renames > 0) {
    ts.sys.writeFile(file, out)
    changed++
    console.log(file + ": " + renames + " renamed")
  }
}

console.log("files changed: " + changed)
EOF

$ tsx codemod.ts
src/math.ts: 1 renamed
src/use.ts: 3 renamed
src/cart.ts: 1 renamed
files changed: 3

$ cat src/math.ts
export function sum(a: number, b: number) {
    return a + b;
}

$ cat src/use.ts
import { sum } from "./math.ts";
export const total = sum(sum(1, 2), 3);

$ cat src/cart.ts
export const cart = new Set<string>();
cart.sum("apple");
```

- `src/math.ts: 1 renamed` is the name of the function declaration.
- `src/use.ts: 3 renamed` is the name in the import and the two calls, including the nested one.
- `src/cart.ts: 1 renamed` is a bug. The codemod turned `cart.add("apple")` into `cart.sum("apple")`, and a `Set` has no `sum` method.
- All three files came back in the style of the printer, with a four-space indent and semicolons.

## The loop is the whole codemod

Strip away the transformer and the shape is a loop over files. Each file is read, parsed, transformed, printed and written back if it changed.

- `ts.sys` is the file system of the compiler. `readFile` returns the text, or `undefined` when the file is missing, and `writeFile` writes it back, so the script needs no import of the Node `fs` module.
- `renameAddToSum` is the transformer from the transformers lesson, with one addition. It adds one to `renames` each time it replaces a node.
- The loop sets `renames` to `0` before each file and writes the file only when the count is above zero. That is how the codemod knows that it changed something.

Comparing the printed output with the original text would not tell you that. The printer reformats, so a file with no `add` in it at all still prints differently when it uses another style, and the codemod would rewrite it for nothing. Counting the renames writes only the files that the rename touched.

The counter also makes the codemod safe to run twice. The files now say `sum`, so there is no `add` left to rename.

```console runnable
$ tsx codemod.ts
files changed: 0
```

## Names are not symbols

The rename in `cart.ts` broke the code, and the type checker proves it. `--allowImportingTsExtensions` lets `tsc` accept the `.ts` extension in the import of `use.ts`.

```console runnable
$ tsc --noEmit --allowImportingTsExtensions src/*.ts; echo "exit $?"
src/cart.ts(2,6): error TS2339: Property 'sum' does not exist on type 'Set<string>'.
exit 1
```

`src/cart.ts(2,6)` is line 2, column 6, where `sum` follows `cart.`. TS2339 says that `Set<string>` has no property named `sum`, and `exit 1` is the failed check. The codemod matched a name, and two different things in this project are called `add`.

The fix is the checker. Every name resolves to a *symbol*, the identity of the thing that it refers to, as the type checker lesson showed. The function `add` in `math.ts` has one symbol, the `add` method of `Set` has another, and a codemod that compares symbols renames only the one that you mean. `rename-symbol.ts` does that. Start again from the clean copies.

```console runnable
$ cp orig/*.ts src/

$ cat > rename-symbol.ts <<'EOF'
import ts from "typescript6"

// Rename the function `add` declared in src/math.ts to `sum`, and nothing else.
const targets = ["src/math.ts", "src/use.ts", "src/cart.ts"]

const program = ts.createProgram(targets, {
  noEmit: true,
  allowImportingTsExtensions: true,
  module: ts.ModuleKind.ESNext,
  moduleResolution: ts.ModuleResolutionKind.Bundler,
})
const checker = program.getTypeChecker()

// The symbol of the declaration to rename.
const math = program.getSourceFile("src/math.ts")!
const decl = math.statements.find(ts.isFunctionDeclaration)!
const target = checker.getSymbolAtLocation(decl.name!)

// An imported name is an alias. Follow it to the symbol that it imports.
function resolve(node: ts.Node): ts.Symbol | undefined {
  const symbol = checker.getSymbolAtLocation(node)
  if (symbol && symbol.flags & ts.SymbolFlags.Alias) return checker.getAliasedSymbol(symbol)
  return symbol
}

let renames = 0
const renameTarget: ts.TransformerFactory<ts.SourceFile> = (context) => (root) => {
  const visit: ts.Visitor = (node) => {
    if (ts.isIdentifier(node) && node.text === "add" && resolve(node) === target) {
      renames++
      return ts.factory.createIdentifier("sum")
    }
    return ts.visitEachChild(node, visit, context)
  }
  return ts.visitNode(root, visit) as ts.SourceFile
}

const printer = ts.createPrinter()
let changed = 0

for (const file of targets) {
  const sf = program.getSourceFile(file)!
  renames = 0
  const result = ts.transform(sf, [renameTarget])
  const out = printer.printFile(result.transformed[0])
  result.dispose()
  if (renames > 0) {
    ts.sys.writeFile(file, out)
    changed++
    console.log(file + ": " + renames + " renamed")
  }
}

console.log("files changed: " + changed)
EOF

$ tsx rename-symbol.ts
src/math.ts: 1 renamed
src/use.ts: 3 renamed
files changed: 2

$ cat src/cart.ts
export const cart = new Set<string>()
cart.add("apple")

$ tsc --noEmit --allowImportingTsExtensions src/*.ts; echo "exit $?"
exit 0
```

`math.ts` and `use.ts` changed as before, and `cart.ts` was not touched at all. It still has its original formatting, because the codemod never wrote it. `tsc` finds no error and exits with `0`. These are the changes in the script.

- `createProgram` builds a whole program from the three files, so that the checker can resolve names across them. `allowImportingTsExtensions` accepts the `.ts` import, `noEmit` says that the program only reads, and `module` with `moduleResolution` set to `Bundler` resolves `./math.ts` the way a bundler does.
- `target` is the symbol of the declaration to rename. The script finds the function declaration in `math.ts` and asks `getSymbolAtLocation` for the symbol of its name.
- `resolve` asks the checker for the symbol of any identifier. The `add` in `use.ts` is an import, and an import binding is an *alias* with a symbol of its own. When the `Alias` flag is set, `getAliasedSymbol` follows the alias to the symbol that it imports, which is `target`.
- The visitor renames an identifier only when its text is `add` and it resolves to `target`. The text test comes first, because it is cheap, so the checker is asked only about identifiers named `add`. The `add` of `Set` fails the symbol test.
- The loop transforms the source files of the program, which are already parsed, instead of reading and parsing each file again.

The language service from the last lesson has this built in. Its `findRenameLocations` takes a file and a position and returns the text span of every reference to that symbol, which is what an editor uses for rename.

## Why this one reformats, and what a real codemod does instead

Look at the output again. `return a + b` came back as `return a + b;` with a four-space indent, and the import gained a semicolon. The codemod reformatted every file that it wrote, for the reason that you saw when you first printed a transformed tree. `printer.printFile` rebuilds text from the tree, and the tree has no whitespace. On a project that already uses the style of the printer, or one that you run a formatter over afterwards as [[linting-and-formatting]] shows, this is fine. On a real codebase it is not. You do not want the rename of one function to reformat a thousand lines and bury the real change in a diff that nobody can review.

So a codemod that ships does not print the whole tree. It finds the text span of each node that it changed, from the `getStart()` and `getEnd()` offsets that every node has in the original source. Then it splices the new text into the original string at those spans and leaves every other byte exactly as it was. The result is a minimal diff in which only the renamed identifiers change. That takes more bookkeeping than this lesson shows, and libraries such as ts-morph and jscodeshift do it for you. The point of building the printing version by hand is that you now know what the library saves you from.

This is also the moment to be clear about the boundary with [[codegen]]. A codemod edits code that exists, and generation writes code that did not exist. Both can end in a printed tree, but a codemod starts by parsing, and codegen starts from a schema or a spec.

## When a codemod is the right tool

Reach for a codemod when the change is structural and repeated. Examples are renaming an API across a repository, replacing a deprecated call with its successor, adding a field to every object of a shape and migrating an import style. The cost is real, because writing the transformer takes longer than writing a regex, so it pays off at scale or when correctness matters more than speed. For a one-off edit to three files, do it by hand. For the same edit to three hundred files, a codemod is the only sane option. It works on the same tree that the compiler uses, and with the checker it renames exactly the symbol that you mean, which text matching never can.

```quiz
id: ca-codemod-reformat
question: "Why does this codemod reformat the files that it changes, and what does a production codemod do differently?"
options:
  - text: "`printer.printFile` rebuilds text from the tree, which has no whitespace, so the whole file is reformatted, because a production codemod instead splices new text into the span of each changed node in the original source"
    correct: true
  - "It reformats on purpose to enforce a style, because production codemods turn that off with a flag"
  - "The transform changes the indentation, because printing is unrelated to formatting"
  - "There is no difference, because production codemods also print the whole file"
explain: "Printing the tree reformats everything, because whitespace is not in the AST. To keep a diff that people can review, real codemods replace only the changed spans, using the start and end offsets of each node."
```

```quiz
id: ca-codemod-vs-regex
question: "Why is a codemod more correct than a regex for renaming the identifier `add` to `sum`?"
options:
  - text: "It works on the parsed tree, so it renames identifiers and not the text `add` inside `address`, a string or a comment, because the parser knows which characters form an identifier"
    correct: true
  - "A regex cannot match the word `add` at all, because regexes have no word boundaries"
  - "A codemod is faster to write than a regex, because the compiler does the work"
  - "A codemod edits files without reading them first, because it works on the tree"
explain: "The codemod renames nodes that the parser identified as identifiers. A regex matches text, so it also hits `address`, the contents of strings and comments. Matching the identifier by name is still not enough on its own, because the `add` method of a `Set` has the same name. Comparing symbols with the checker renames only the function that you mean."
```

```mistakes
- **Reaching for a codemod on a one-off change.** Writing the transformer costs more than the edit. Codemods pay off at scale, and for three files you edit by hand.
- **Matching identifiers by name alone.** Every identifier with the same text gets renamed, such as `cart.add` on a `Set` in the demo, which `tsc` then rejects with TS2339. Build a `Program` and compare the symbol of each identifier with the symbol of the declaration.
- **Printing the whole tree on a real codebase.** It reformats everything and buries your change. Splice the changed spans, or use a library that keeps the formatting.
- **Deciding what to write by comparing the printed output with the original.** The printer reformats, so a file in another style prints differently even when nothing was renamed, and it gets rewritten for nothing. Count the replacements in the visitor and write only when the count is above zero.
- **Forgetting that `ts.sys.readFile` returns `undefined` for a missing file.** Check for it before parsing. Otherwise `createSourceFile` gets `undefined` and throws `Cannot read properties of undefined (reading 'length')`.
- **Confusing a codemod with codegen.** A codemod parses existing code and rewrites it, and [[codegen]] writes new code from a schema. When the job is to change existing code, parse it first instead of building it from scratch with the factory.
```

## Practice

```task
id: codemod-rename-across-files
title: Rename an identifier across a small project
goal: |
  Work in `~/lab/the-compiler-api/codemod`. The setup writes two files
  under `src/`. `src/api.ts` declares `export function fetchUser(id: number)`,
  and `src/page.ts` imports `fetchUser` and calls it with `1`.

  Write `mod.ts` that renames every identifier `fetchUser` to `loadUser`
  in both files and writes each changed file back. For each changed file
  it prints `rewrote ` and the path. At the end it prints `changed: ` and
  the number of changed files.

  The first check looks for `factory.createIdentifier` in `mod.ts` and
  expects `ok`. The second writes both files again, runs `tsx mod.ts`
  and expects `rewrote src/api.ts`, `rewrote src/page.ts` and
  `changed: 2`. The last two checks expect `ok` when `src/api.ts`
  contains `export function loadUser` and `src/page.ts` contains
  `loadUser(1)`.
folder: /home/learner/lab/the-compiler-api/codemod
setup: |
  mkdir -p /home/learner/lab/the-compiler-api/codemod/src
  cat > /home/learner/lab/the-compiler-api/codemod/src/api.ts <<'EOF'
  export function fetchUser(id: number) {
    return { id }
  }
  EOF
  cat > /home/learner/lab/the-compiler-api/codemod/src/page.ts <<'EOF'
  import { fetchUser } from "./api.ts"
  export const u = fetchUser(1)
  EOF
hints:
  - 'Reuse the rename transformer. When `ts.isIdentifier(node) && node.text === "fetchUser"` is true, return `ts.factory.createIdentifier("loadUser")`, and otherwise return `ts.visitEachChild(node, visit, context)`.'
  - 'Loop over `["src/api.ts", "src/page.ts"]` with `ts.sys.readFile`, `ts.createSourceFile`, `ts.transform` and `ts.createPrinter().printFile`. Write a file back with `ts.sys.writeFile` only when it changed. Both files contain `fetchUser`, so comparing the printed output with the original text also works here.'
  - 'Count the files that you rewrite and print `changed: ` with the count at the end.'
checks:
  - name: It uses the factory to build the new name
    run: cd /home/learner/lab/the-compiler-api/codemod && grep -q 'factory.createIdentifier' mod.ts && echo ok
    expect: ok
  - name: Running it rewrites both files and reports the count
    run: |
      cd /home/learner/lab/the-compiler-api/codemod
      printf 'export function fetchUser(id: number) {\n  return { id }\n}\n' > src/api.ts
      printf 'import { fetchUser } from "./api.ts"\nexport const u = fetchUser(1)\n' > src/page.ts
      tsx mod.ts
    expect: |
      rewrote src/api.ts
      rewrote src/page.ts
      changed: 2
  - name: The exported function was renamed
    run: cd /home/learner/lab/the-compiler-api/codemod && grep -q 'export function loadUser' src/api.ts && echo ok
    expect: ok
  - name: The call site was renamed
    run: cd /home/learner/lab/the-compiler-api/codemod && grep -q 'loadUser(1)' src/page.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-compiler-api/codemod
  cat > mod.ts <<'EOF'
  import ts from "typescript6"

  const targets = ["src/api.ts", "src/page.ts"]

  const rename: ts.TransformerFactory<ts.SourceFile> = (context) => (root) => {
    const visit: ts.Visitor = (node) => {
      if (ts.isIdentifier(node) && node.text === "fetchUser") {
        return ts.factory.createIdentifier("loadUser")
      }
      return ts.visitEachChild(node, visit, context)
    }
    return ts.visitNode(root, visit) as ts.SourceFile
  }

  const printer = ts.createPrinter()
  let changed = 0

  for (const file of targets) {
    const text = ts.sys.readFile(file)
    if (text === undefined) continue
    const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true)
    const result = ts.transform(sf, [rename])
    const out = printer.printFile(result.transformed[0])
    result.dispose()
    if (out !== text) {
      ts.sys.writeFile(file, out)
      changed++
      console.log("rewrote " + file)
    }
  }

  console.log("changed: " + changed)
  EOF
  tsx mod.ts
```
