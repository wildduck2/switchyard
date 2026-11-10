---
id: a-small-codemod
title: "A small codemod"
summary: "A codemod is an automated edit to source code that understands the code instead of matching text, and you now have every piece to build one: parse each file with `createSourceFile`, run a `ts.factory` transformer that rewrites the nodes you care about, print the result, and write it back; this lesson assembles the toolkit into a working codemod that renames an exported function across a small project, and is honest about why a shipping codemod splices text rather than printing the whole tree."
minutes: 27
objectives:
  - "Assemble parse, transform, print, and write into one codemod"
  - "Run a transform over several files and report what changed"
  - "Explain why the codemod reformats, and when that is acceptable"
  - "Know when to reach for a codemod instead of a regex or a wrapper library"
sources:
  - title: "Using the Compiler API (TypeScript wiki)"
    url: https://github.com/microsoft/TypeScript/wiki/Using-the-Compiler-API
  - title: "ts-morph — a compiler-API wrapper"
    url: https://ts-morph.com/
resources:
  - title: "ts-morph — manipulation and codemods"
    url: https://ts-morph.com/manipulation/
    kind: docs
    note: "For real codemods, ts-morph wraps this toolkit and preserves formatting. Build one by hand first, as here, then reach for it."
  - title: "jscodeshift"
    url: https://github.com/facebook/jscodeshift
    kind: reference
    note: "The widely used codemod runner. Different API, same idea: parse, transform the tree, print."
---

## Everything in one script

A **codemod** is a program that edits source code by understanding its structure. A regex that renames `add` to `sum` also hits `address` and the word `add` in a comment; a codemod renames the *identifier* `add` and nothing else, because it works on the parsed tree, not the text. You have built every piece already: you parsed and read a tree, you rewrote one with a transformer and printed it, and the checker could tell you what a name refers to. A codemod is those pieces run over a set of files, with the result written back to disk.

Here is one that renames the exported function `add` to `sum` across a two-file project. Watch it set up the files, run, and show the result:

```console runnable
$ mkdir -p src
$ cat > src/math.ts <<'EOF'
export function add(a: number, b: number) {
  return a + b
}
EOF
$ cat > src/use.ts <<'EOF'
import { add } from "./math.ts"
export const total = add(add(1, 2), 3)
EOF
$ cat > codemod.ts <<'EOF'
import ts from "typescript6"

// Rename every identifier `add` to `sum`, across a set of files, in place.
const targets = ["src/math.ts", "src/use.ts"]

const renameAddToSum: ts.TransformerFactory<ts.SourceFile> = (context) => (root) => {
  const visit: ts.Visitor = (node) => {
    if (ts.isIdentifier(node) && node.text === "add") {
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
    console.log("skip (not found): " + file)
    continue
  }
  const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true)
  const result = ts.transform(sf, [renameAddToSum])
  const out = printer.printFile(result.transformed[0])
  result.dispose()
  if (out !== text) {
    ts.sys.writeFile(file, out)
    changed++
    console.log("rewrote " + file)
  }
}

console.log("files changed: " + changed)
EOF
$ tsx codemod.ts
rewrote src/math.ts
rewrote src/use.ts
files changed: 2
$ cat src/math.ts
export function sum(a: number, b: number) {
    return a + b;
}
$ cat src/use.ts
import { sum } from "./math.ts";
export const total = sum(sum(1, 2), 3);
```

It renamed the function declaration in `math.ts` and all three uses in `use.ts` — the import and both calls, including the nested one — and left the file structure otherwise intact. A regex could not have done the nested `add(add(1, 2), 3)` cleanly, and would have had no way to know the `add` in the import binding was the same symbol.

## The loop is the whole codemod

Strip away the transformer and the shape is just a loop over files: read, parse, transform, print, write-if-changed. `ts.sys` is the compiler's own file system — `readFile` returns the text or `undefined` if the file is missing, and `writeFile` writes it back, so the script needs no Node `fs` import. The `renameAddToSum` factory is exactly the transformer you wrote earlier, reused unchanged. And the `out !== text` guard means a file that did not actually change is not rewritten, so the codemod does not touch files it has no business touching and does not churn your git history.

That guard also makes the codemod roughly idempotent: run it a second time and `math.ts` already says `sum`, so there is no `add` to rename and the printed output matches the file — `files changed: 0`. "Roughly", because of the next point.

## Why this one reformats, and what a real codemod does instead

Look at the output again: `return a + b` came back as `return a + b;` with four-space indent, and the import gained a semicolon. The codemod reformatted both files, for the reason you saw when you first printed a transformed tree — `printer.printFile` rebuilds text from the tree, and the tree has no whitespace. On a fresh project that already uses the printer's style (or that you run a formatter over afterwards, see [[linting-and-formatting]]) this is fine. On a real codebase it is not: you do not want a one-identifier rename to reformat a thousand lines and bury the real change in a diff nobody can review.

So a shipping codemod does not print the whole tree. It finds the text span of each node it changed — every node knows its `getStart()` and `getEnd()` offsets in the original source — and splices the new text into the original string at those spans, leaving every other byte exactly as it was. The result is a minimal diff: only the renamed identifiers change. That is more bookkeeping than this lesson shows, and it is what libraries like ts-morph and jscodeshift do for you. The point of building the print version by hand is that you now know precisely what the library is saving you from.

This is also the moment to be clear about the boundary with [[codegen]]: a codemod *edits code that exists*, generation *writes code that did not*. Both end in a printed tree, but a codemod starts by parsing, and codegen starts from a schema or a spec.

## When a codemod is the right tool

Reach for a codemod when the change is structural and repeated: rename an API across a repo, replace a deprecated call with its successor, add a field to every object of a shape, migrate an import style. The cost is real — writing the transformer takes longer than writing the regex — so it pays off at scale or when correctness matters more than speed. For a one-off edit to three files, do it by hand. For the same edit to three hundred, a codemod is the only sane option, and it is correct in a way text matching never is, because it is working on the same tree the compiler does.

```quiz
id: ca-codemod-reformat
question: "Why does this codemod reformat the files it changes, and what does a production codemod do differently?"
options:
  - text: "`printer.printFile` rebuilds text from the tree, which has no whitespace, so the whole file is reformatted. A production codemod splices new text into only the changed node's span in the original source, keeping the diff minimal."
    correct: true
  - "It reformats on purpose to enforce a style; production codemods disable that with a flag."
  - "The transform changes indentation; printing is unrelated."
  - "There is no difference; production codemods also reprint the whole file."
explain: "Printing the tree reformats everything because whitespace is not in the AST. To keep a reviewable diff, real codemods replace only the changed spans using each node's start/end offsets."
```

```quiz
id: ca-codemod-vs-regex
question: "Why is a codemod more correct than a regex for renaming the identifier `add` to `sum`?"
options:
  - text: "It operates on the parsed tree, so it renames only the identifier `add` — not the substring `add` inside `address`, inside a string, or in a comment."
    correct: true
  - "Regexes cannot match the word `add` at all."
  - "A codemod is faster to write than a regex."
  - "A codemod edits files without reading them first."
explain: "The codemod renames nodes the parser identified as the identifier `add`. A regex matches text, so it would also hit `address`, string contents, and comments, and could not tell the import binding is the same symbol."
```

```mistakes
- **Reaching for a codemod on a one-off change.** Writing the transformer costs more than the edit. Codemods pay off at scale; for three files, edit by hand.
- **Printing the whole tree on a real codebase.** It reformats everything and buries your change. Splice the changed spans, or use a formatting-preserving library.
- **Skipping the `out !== text` guard.** Without it you rewrite every file every run, churning git history and timestamps even where nothing changed.
- **Forgetting that `ts.sys.readFile` returns `undefined` for a missing file.** Check for it before parsing, or `createSourceFile` is handed `undefined` and throws.
- **Confusing a codemod with codegen.** A codemod parses existing code and rewrites it; [[codegen]] writes new code from a schema. Do not start a codemod from scratch with the factory when you actually need to parse first.
```

## Exercise

```task
id: codemod-rename-across-files
title: Rename an identifier across a small project
goal: |
  Work in `~/lab/the-compiler-api/codemod`. The setup writes two files under
  `src/`. Write `mod.ts` that renames every identifier `fetchUser` to `loadUser`
  across both files, writes each changed file back, and prints one `rewrote
  <path>` line per changed file followed by `changed: <n>`. Running it must
  print exactly:

  ```
  rewrote src/api.ts
  rewrote src/page.ts
  changed: 2
  ```

  and afterwards `src/api.ts` must contain `export function loadUser` and
  `src/page.ts` must contain `loadUser(`.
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
  - 'Reuse the rename transformer: match `ts.isIdentifier(node) && node.text === "fetchUser"` and return `ts.factory.createIdentifier("loadUser")`, else `ts.visitEachChild`.'
  - 'Loop `["src/api.ts", "src/page.ts"]`: `ts.sys.readFile`, `ts.createSourceFile`, `ts.transform`, `ts.createPrinter().printFile`, and write back with `ts.sys.writeFile` only when the output differs.'
  - 'Count the rewrites and print `changed: <count>` at the end.'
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
