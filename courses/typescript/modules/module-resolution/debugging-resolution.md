---
id: debugging-resolution
title: "Debugging resolution"
summary: "When an import will not resolve, the worst thing you can do is guess — and `--traceResolution` means you never have to, because it prints every file the compiler checked and every rule it applied on the way to a hit or a miss. This lesson reads a successful trace line by line to see extension substitution happen, then reads a failing one to diagnose a `TS2307` from the evidence, and turns the trace into a short checklist for the usual causes: a missing extension, an uninstalled package, missing types, or the wrong `exports` condition."
minutes: 26
objectives:
  - "Run `tsc --traceResolution` and find the block for one module"
  - "Read a successful trace and identify the mode, conditions and the file chosen"
  - "Read a failing trace and locate why the module was not resolved"
  - "Map common failures — missing extension, uninstalled package, missing `@types`, wrong condition — to what the trace shows"
  - "Reach for the trace before guessing at a resolution error"
sources:
  - title: "TypeScript: traceResolution"
    url: https://www.typescriptlang.org/tsconfig/#traceResolution
  - title: "TypeScript Handbook: Modules reference — tracing resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#traceresolution
  - title: "TypeScript: error TS2307"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#cannot-find-module
resources:
  - title: "TypeScript: explainFiles"
    url: https://www.typescriptlang.org/tsconfig/#explainFiles
    kind: reference
    note: "A companion flag that lists every file the program included and why. Pairs with `--traceResolution` when the question is not how a module resolved but why a file was pulled in at all."
  - title: "TypeScript Handbook: Modules reference — the resolution algorithm"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#module-resolution
    kind: docs
    note: "The algorithm the trace is narrating, step by step. Read it alongside a trace to connect each printed line to the rule it came from."
---

## Stop guessing — ask the compiler

Every resolution failure has an exact cause: the compiler looked in specific places, applied specific rules, and did not find a file. You do not have to reconstruct that from a one-line `TS2307`. The `--traceResolution` flag makes the compiler print the whole search — every path it tried, every rule it applied — so diagnosis becomes reading rather than guessing.

The output is one block per module, bracketed by `========` banners, and it is long, so the move is to run it and read the block for the import that is failing. Start by reading a trace that *succeeds*, so the shape is familiar before you need it under pressure.

## Reading a successful trace

Take a relative import that resolves — the `.js`-for-`.ts` case from earlier in the module — and trace it:

```console
$ tsc --traceResolution
...
======== Resolving module './util.js' from '~/lab/module-resolution/dbg/main.ts'. ========
Explicitly specified module resolution kind: 'NodeNext'.
Resolving in ESM mode with conditions 'import', 'types', 'node'.
Loading module as file / folder, candidate module location '~/lab/module-resolution/dbg/util.js', target file types: TypeScript, JavaScript, Declaration, JSON.
File name '~/lab/module-resolution/dbg/util.js' has a '.js' extension - stripping it.
File '~/lab/module-resolution/dbg/util.ts' exists - use it as a name resolution result.
======== Module name './util.js' was successfully resolved to '~/lab/module-resolution/dbg/util.ts'. ========
```

Six lines tell the whole story. The compiler is resolving `./util.js`; it uses `NodeNext`; it resolves **in ESM mode** with the conditions `import`, `types`, `node` (so this file is an ES module); it treats `util.js` as the candidate; it sees the `.js` extension and **strips it**; it finds `util.ts` and uses that. That stripping line is extension substitution — the rule from the *extensions and specifiers* lesson — happening in front of you. A healthy trace ends with `was successfully resolved to` and the real file on disk.

The two lines to anchor on in any trace are the mode line (`Resolving in ESM mode` or `CJS mode`, with the conditions) and the final banner. The mode tells you which rules are in force — an extensionless import is fine in CJS mode and fatal in ESM mode — and the banner tells you whether it ended in a file or in nothing.

```quiz
id: dr-strip
question: "A trace line reads: `File name '.../util.js' has a '.js' extension - stripping it.` What is the compiler doing?"
options:
  - text: "Extension substitution — looking for the `.ts` source behind the `.js` specifier you wrote"
    correct: true
  - "Deleting the `util.js` file from disk"
  - "Reporting an error about the extension"
  - "Refusing to resolve the import"
explain: "The specifier names the emitted `.js`; the compiler strips the extension and looks for the `.ts` source that would produce it. The next line confirms it found `util.ts`. This is the normal, successful path under the Node modes."
```

## Reading a failing trace

Now a miss. Import a package that is not there and trace it:

```console
$ tsc --traceResolution
...
======== Resolving module 'ghost-pkg' from '~/lab/module-resolution/dbg/main.ts'. ========
Explicitly specified module resolution kind: 'NodeNext'.
Resolving in ESM mode with conditions 'import', 'types', 'node'.
Loading module 'ghost-pkg' from 'node_modules' folder, target file types: TypeScript, JavaScript, Declaration, JSON.
Searching all ancestor node_modules directories for preferred extensions: TypeScript, Declaration.
Directory '~/lab/module-resolution/dbg/node_modules' does not exist, skipping all lookups in it.
Directory '~/lab/module-resolution/node_modules' does not exist, skipping all lookups in it.
...
Searching all ancestor node_modules directories for fallback extensions: JavaScript, JSON.
...
======== Module name 'ghost-pkg' was not resolved. ========
main.ts(1,23): error TS2307: Cannot find module 'ghost-pkg' or its corresponding type declarations.
```

Read it the same way. `ghost-pkg` is a bare specifier, so the compiler loads it **from the `node_modules` folder**, searching every ancestor `node_modules` up the tree — first for *preferred extensions* (TypeScript and Declaration files), then for *fallback extensions* (JavaScript and JSON). Here each directory reports `does not exist, skipping all lookups in it`: there is no `node_modules` at all. The block ends with `was not resolved`, and only then does the familiar `TS2307` print. The trace turned a vague "cannot find module" into a precise fact — nothing was installed — and the fix follows from the fact: run the install.

## From the trace to the fix

The failing trace distinguishes causes that `TS2307` alone blurs together. Learn to read which one you are looking at:

| What the trace shows | The cause | The fix |
|----------------------|-----------|---------|
| `does not exist, skipping` for every `node_modules` | The package is not installed (or the name is misspelled) | Install it, or correct the specifier |
| It finds a `.js` but checks `@types/<pkg>` and misses | The package ships no types and no `@types` is installed | `npm i -D @types/<pkg>` |
| `Entering conditional exports` then no condition matches | The `exports` map has no entry for this subpath/condition | Import a listed subpath, or the package is missing a `types` condition |
| A relative candidate with no extension, in ESM mode | A missing file extension (`TS2835`) | Add `.js` (or `.ts`) to the specifier |

The same flag answers the question whichever way it failed, and when the real question is "why is this file even in my program" rather than "how did this import resolve," its companion `--explainFiles` lists every file the compiler included and the reason it was pulled in. Between the two, a resolution mystery is always answerable from evidence. The `@types` case here is the subject of the [[typing-an-untyped-library]] module, if a trace sends you looking for declarations that do not exist.

```mistakes
- **Guessing at a `TS2307` instead of tracing it.** The one-line error hides the cause; `--traceResolution` shows exactly where the compiler looked and why it stopped.
- **Reading the trace from the top only.** The two lines that matter are the mode-and-conditions line and the final `was successfully resolved` / `was not resolved` banner. Find those first.
- **Ignoring the mode line.** `ESM mode` and `CJS mode` enforce different rules; a trace in the mode you did not expect (because of `"type"` in `package.json`) is often the whole bug.
- **Forgetting `--traceResolution` prints every module.** Pipe it through a search for the one specifier you care about rather than scrolling the whole program's resolution.
```

## Practice

```task
id: dr-read-success
title: Trace a resolution that succeeds
goal: |
  Work in `~/lab/module-resolution/trace`. Make an ESM project (`package.json` with `"type": "module"`, a `nodenext` `tsconfig.json`). Create `helper.ts` exporting `const ok = true`, and `main.ts` importing it with the `.js` specifier `import { ok } from "./helper.js"`. Run `tsc --traceResolution` and confirm the trace reports the module was successfully resolved to the `.ts` file.
setup: |
  mkdir -p /home/learner/lab/module-resolution/trace
hints:
  - 'The specifier is `./helper.js` even though the source is `helper.ts`.'
  - 'The success banner contains the phrase `was successfully resolved`.'
  - 'Pipe the trace through grep to find the line.'
checks:
  - name: The trace reports a successful resolution
    run: 'cd /home/learner/lab/module-resolution/trace && tsc --traceResolution 2>&1 | grep -q "was successfully resolved" && echo ok'
    expect: ok
  - name: It resolves to the .ts source
    run: 'cd /home/learner/lab/module-resolution/trace && tsc --traceResolution 2>&1 | grep -q "helper.ts. exists" && echo ok'
    expect: ok
solution: |
  cd ~/lab/module-resolution/trace
  cat > package.json <<'EOF'
  { "name": "trace", "type": "module" }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "module": "nodenext",
      "moduleResolution": "nodenext",
      "noEmit": true
    }
  }
  EOF
  cat > helper.ts <<'EOF'
  export const ok = true
  EOF
  cat > main.ts <<'EOF'
  import { ok } from "./helper.js"
  console.log(ok)
  EOF
  tsc --traceResolution
```

```task
id: dr-diagnose-fail
title: Diagnose a failure from the trace
goal: |
  Still in `~/lab/module-resolution/trace`, change `main.ts` to import a package that does not exist: `import { x } from "nope-pkg"`. Run `tsc --traceResolution` and confirm the trace ends with the module not being resolved, and that `tsc` reports `TS2307`.
setup: |
  mkdir -p /home/learner/lab/module-resolution/trace
hints:
  - 'A bare specifier is searched in `node_modules`; there is no such package.'
  - 'The failure banner contains the phrase `was not resolved`.'
  - 'The compiler also prints `TS2307` for the missing module.'
checks:
  - name: The trace reports the module was not resolved
    run: 'cd /home/learner/lab/module-resolution/trace && tsc --traceResolution 2>&1 | grep -q "was not resolved" && echo ok'
    expect: ok
  - name: The compiler reports TS2307
    run: 'cd /home/learner/lab/module-resolution/trace && tsc 2>&1 | grep -q TS2307 && echo ok'
    expect: ok
solution: |
  cd ~/lab/module-resolution/trace
  cat > main.ts <<'EOF'
  import { x } from "nope-pkg"
  console.log(x)
  EOF
  tsc --traceResolution || true
  tsc || true
```
