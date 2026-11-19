---
id: debugging-resolution
title: "Debugging resolution"
summary: "When an import will not resolve, the worst thing you can do is guess, and `--traceResolution` means that you never have to. It prints every folder that the compiler checked and every rule that it applied on the way to a hit or a miss. This lesson reads a successful trace line by line to see extension substitution happen, then reads a failing one to diagnose a `TS2307` from the evidence. It ends with a table that maps the usual causes to what the trace shows, such as a missing extension, a package that is not installed, missing types or the wrong `exports` condition."
minutes: 26
objectives:
  - "Run `tsc --traceResolution` and find the block for one module"
  - "Read a successful trace and identify the mode, conditions and the file chosen"
  - "Read a failing trace and locate why the module was not resolved"
  - "Map common failures, such as a missing extension or a missing package, to what the trace shows"
  - "Reach for the trace before guessing at a resolution error"
sources:
  - title: "TSConfig Reference: traceResolution"
    url: https://www.typescriptlang.org/tsconfig/#traceResolution
  - title: "TypeScript Handbook: Modules reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#traceresolution
  - title: "TypeScript Handbook: Cannot find module"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#cannot-find-module
resources:
  - title: "TSConfig Reference: explainFiles"
    url: https://www.typescriptlang.org/tsconfig/#explainFiles
    kind: reference
    note: "A companion flag that lists every file in the program and why it was included. It pairs with `--traceResolution` when the question is not how a module resolved but why a file was pulled in at all."
  - title: "TypeScript Handbook: Module resolution"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#module-resolution
    kind: docs
    note: "The algorithm that the trace narrates, step by step. Read it alongside a trace to connect each printed line to the rule that it came from."
---

## Stop guessing and ask the compiler

Every resolution failure has an exact cause. The compiler looked in specific places, applied specific rules and did not find a file. You do not have to reconstruct that from a one-line `TS2307`. The `--traceResolution` flag makes the compiler print the whole search, with every path that it tried and every rule that it applied, so diagnosis becomes reading rather than guessing.

The output is one block per module, between two `========` banners. In a real project it is long, so you run it and read the block for the import that is failing. Start by reading a trace that succeeds, so that the shape is familiar before you need it under pressure.

## Reading a successful trace

Build a small project with a relative import that resolves, the `.js` specifier for a `.ts` file from earlier in the module, and trace it:

```console runnable
$ mkdir -p ~/lab/module-resolution/dbg

$ cd ~/lab/module-resolution/dbg

$ cat > package.json <<'EOF'
{ "name": "dbg", "type": "module" }
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "module": "nodenext",
    "moduleResolution": "nodenext",
    "noEmit": true
  }
}
EOF

$ cat > util.ts <<'EOF'
export const n = 1
EOF

$ cat > main.ts <<'EOF'
import { n } from "./util.js"
console.log(n)
EOF

$ tsc --traceResolution
======== Resolving module './util.js' from '/home/learner/lab/module-resolution/dbg/main.ts'. ========
Explicitly specified module resolution kind: 'NodeNext'.
Resolving in ESM mode with conditions 'import', 'types', 'node'.
Loading module as file / folder, candidate module location '/home/learner/lab/module-resolution/dbg/util.js', target file types: TypeScript, JavaScript, Declaration, JSON.
File name '/home/learner/lab/module-resolution/dbg/util.js' has a '.js' extension - stripping it.
File '/home/learner/lab/module-resolution/dbg/util.ts' exists - use it as a name resolution result.
======== Module name './util.js' was successfully resolved to '/home/learner/lab/module-resolution/dbg/util.ts'. ========
```

The commands before `tsc` print nothing, and the trace is the whole output of `tsc`. Its seven lines tell the story in order:

- The first banner names the specifier, `./util.js`, and the file that imports it.
- `Explicitly specified module resolution kind: 'NodeNext'.` says that the strategy came from `moduleResolution` in the config.
- `Resolving in ESM mode with conditions 'import', 'types', 'node'.` says that `main.ts` is an ES module, because the `package.json` beside it has `"type": "module"`. It also lists the conditions that the compiler accepts.
- `Loading module as file / folder` says that the specifier is a relative path, so the compiler treats it as a file or a folder, and it names the candidate, `util.js`.
- `has a '.js' extension - stripping it.` is extension substitution, the rule from the second lesson of this module, happening in front of you.
- `File '.../util.ts' exists - use it as a name resolution result.` says that the compiler found the source.
- The last banner reports the result, `was successfully resolved to`, with the real file on disk.

The two lines to anchor on in any trace are the mode line, `Resolving in ESM mode` or `Resolving in CJS mode` with its conditions, and the final banner. The mode tells you which rules are in force. An import without an extension is fine in CJS mode and fails in ESM mode. The banner tells you whether the search ended in a file or in nothing.

```quiz
id: dr-strip
question: "A trace line reads `File name '.../util.js' has a '.js' extension - stripping it.` What is the compiler doing?"
options:
  - text: "Extension substitution, because it looks for the `.ts` source behind the `.js` specifier that you wrote"
    correct: true
  - "Deleting a file, because it removes `util.js` from disk"
  - "Reporting an error, because the extension is wrong"
  - "Refusing the import, because `.js` specifiers are not allowed"
explain: "The specifier names the emitted `.js`, so the compiler strips the extension and looks for the `.ts` source that would produce it. The next line confirms that it found `util.ts`. This is the normal, successful path under the Node modes."
```

## Reading a failing trace

Now a miss. Import a package that is not installed, and trace it:

```console runnable
$ cat > main.ts <<'EOF'
import { ghost } from "ghost-pkg"
console.log(ghost)
EOF

$ tsc --traceResolution
======== Resolving module 'ghost-pkg' from '/home/learner/lab/module-resolution/dbg/main.ts'. ========
Explicitly specified module resolution kind: 'NodeNext'.
Resolving in ESM mode with conditions 'import', 'types', 'node'.
File '/home/learner/lab/module-resolution/dbg/package.json' exists according to earlier cached lookups.
Loading module 'ghost-pkg' from 'node_modules' folder, target file types: TypeScript, JavaScript, Declaration, JSON.
Searching all ancestor node_modules directories for preferred extensions: TypeScript, Declaration.
Directory '/home/learner/lab/module-resolution/dbg/node_modules' does not exist, skipping all lookups in it.
Directory '/home/learner/lab/module-resolution/node_modules' does not exist, skipping all lookups in it.
Directory '/home/learner/lab/node_modules' does not exist, skipping all lookups in it.
Directory '/home/learner/node_modules/@types' does not exist, skipping all lookups in it.
Directory '/home/node_modules' does not exist, skipping all lookups in it.
Directory '/node_modules' does not exist, skipping all lookups in it.
Searching all ancestor node_modules directories for fallback extensions: JavaScript, JSON.
Directory '/home/learner/lab/module-resolution/dbg/node_modules' does not exist, skipping all lookups in it.
Directory '/home/learner/lab/module-resolution/node_modules' does not exist, skipping all lookups in it.
Directory '/home/learner/lab/node_modules' does not exist, skipping all lookups in it.
Directory '/home/node_modules' does not exist, skipping all lookups in it.
Directory '/node_modules' does not exist, skipping all lookups in it.
======== Module name 'ghost-pkg' was not resolved. ========
main.ts(1,23): error TS2307: Cannot find module 'ghost-pkg' or its corresponding type declarations.
```

The `cat` command prints nothing. Read the trace the same way. `ghost-pkg` is a bare specifier, so the compiler loads it from `node_modules`. The line about `package.json` says that the compiler already read the manifest that makes `main.ts` an ES module. Then it searches every ancestor folder up the tree, first for preferred extensions, TypeScript and declaration files, and then for fallback extensions, JavaScript and JSON.

Most folders report `does not exist, skipping all lookups in it`. `/home/learner/node_modules` is the exception. It exists, because the lab keeps its shared packages, such as `tsx` and `zod`, in it. So the compiler looked inside it and found no `ghost-pkg`. The only line that it prints for that folder is the missing `@types` folder inside it, where the compiler would look for separate type declarations. The block ends with `was not resolved`, and only then does the familiar `TS2307` print, at `(1,23)`, the import string. The trace turned a vague `Cannot find module` into a precise fact. No folder on the way up holds `ghost-pkg`, so the fix is to install it, or to correct a misspelled name.

## From the trace to the fix

The trace tells apart causes that one error message blurs together. Learn to read which one you are looking at:

| What the trace shows | The cause | The fix |
|----------------------|-----------|---------|
| Both passes search every `node_modules` and end with `was not resolved`, then `TS2307` | The package is not installed, or the name is misspelled | Install it, or correct the specifier |
| The fallback pass resolves to a `.js` file, then `TS7016`, `Could not find a declaration file` | The package ships no types, and no `@types` package is installed | Install `@types/<pkg>`, or write a declaration |
| `Entering conditional exports`, then `Saw non-matching condition` for every condition | The `exports` map has no target for this condition or subpath, such as a package that lists only `require` | Import a subpath or condition that the map lists |
| A relative candidate with no extension, in ESM mode, then `was not resolved` and `TS2835` | A missing file extension | Add `.js`, or `.ts`, to the specifier |

The same flag answers the question whichever way the import failed. When the real question is why a file is in your program at all, rather than how an import resolved, its companion `--explainFiles` lists every file that the compiler included and the reason that it was pulled in, down to library files such as `lib.es2025.d.ts`. Between the two, every resolution mystery can be answered from evidence. [[typing-an-untyped-library]] covers the `TS7016` case, for when a trace sends you looking for declarations that do not exist.

```mistakes
- **Guessing at a `TS2307` instead of tracing it.** The one-line error hides the cause, and `--traceResolution` shows where the compiler looked and why it stopped.
- **Reading the trace from the top only.** The two lines that matter are the mode line with its conditions and the final banner, `was successfully resolved` or `was not resolved`. Find those first.
- **Ignoring the mode line.** `ESM mode` and `CJS mode` enforce different rules. A trace in the mode that you did not expect, because of the `"type"` field in `package.json`, is often the whole bug.
- **Forgetting that `--traceResolution` prints every module.** Pipe it through `grep` for the one specifier that you care about, rather than scrolling through the resolution of the whole program.
```

## Practice

```task
id: dr-read-success
title: Trace a resolution that succeeds
goal: |
  Work in `~/lab/module-resolution/trace`. Make an ESM project, with a `package.json` that has `"type": "module"` and a `tsconfig.json` that uses `nodenext`. Create a `helper.ts` that exports `const ok = true`, and a `main.ts` that imports it with the `.js` specifier, as `import { ok } from "./helper.js"`. Run `tsc --traceResolution`, and confirm that the trace reports that the module was successfully resolved to the `.ts` file.

  One check runs the trace and looks for `was successfully resolved`. Another looks in the trace for the line that says that `helper.ts` exists.
setup: |
  mkdir -p /home/learner/lab/module-resolution/trace
hints:
  - 'The specifier is `./helper.js` even though the source is `helper.ts`.'
  - 'The success banner contains the phrase `was successfully resolved`.'
  - 'Pipe the trace through `grep` to find the line.'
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
  Work in `~/lab/module-resolution/trace`, which still holds the project from the last task. Change `main.ts` to import a package that does not exist, with `import { x } from "nope-pkg"`. Run `tsc --traceResolution`, and confirm that the trace ends with the module not resolved and that `tsc` reports `TS2307`.

  One check runs the trace and looks for `was not resolved`. Another runs `tsc` and looks for `TS2307` in its output.
setup: |
  mkdir -p /home/learner/lab/module-resolution/trace
hints:
  - 'A bare specifier is searched for in `node_modules`, and there is no such package.'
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
