---
id: triple-slash-directives
title: "Triple-slash directives"
summary: "A triple-slash directive is a single-line comment at the very top of a file — `/// <reference ... />` — that the compiler reads as an instruction rather than a comment, and it comes in three forms: `path` to include another file, `types` to depend on an `@types` package, and `lib` to pull in a built-in library. This lesson triggers the `TS2304` a file gets when it relies on ambient names it never pulled in, then fixes it with each of the three directives and explains where they still belong in a world of modules and `tsconfig.json`."
minutes: 25
objectives:
  - "Include a declaration file from another with `/// <reference path />`"
  - "Depend on an `@types` package with `/// <reference types />`"
  - "Pull a built-in library into one file with `/// <reference lib />`"
  - "Place a directive correctly — at the top, before any statement"
  - "Know that directives are legacy, kept for `.d.ts` files and edge cases"
sources:
  - title: "TypeScript Handbook: Triple-Slash Directives"
    url: https://www.typescriptlang.org/docs/handbook/triple-slash-directives.html
  - title: "TypeScript Handbook: Modules — Reference directives"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#reference-directives
  - title: "TypeScript tsconfig reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
resources:
  - title: "TypeScript Handbook: Triple-Slash Directives"
    url: https://www.typescriptlang.org/docs/handbook/triple-slash-directives.html#-reference-path-
    kind: docs
    note: "The reference for all three forms, including the rule that a directive must precede any statement. The modern replacements — imports and `tsconfig.json` — are covered in [[modules]] and [[tsconfig-in-depth]]."
  - title: "DefinitelyTyped: the @types ecosystem"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
    kind: reference
    note: "The source of the `@types` packages a `types` directive names. Consuming one for an untyped library is the subject of [[typing-an-untyped-library]]."
---

## A comment the compiler obeys

Most `//` comments are ignored by the compiler. A **triple-slash directive** is the exception: a comment that begins with three slashes and holds a single self-closing XML tag, placed at the very top of a file, which the compiler reads as an instruction. There are three, and each answers "this file also needs something that is not an import":

- `/// <reference path="./other.d.ts" />` — include another file in the compilation.
- `/// <reference types="node" />` — depend on an `@types` package.
- `/// <reference lib="esnext" />` — pull in a built-in library.

They are a relic of the era before ES modules, but they have not gone away: declaration files use them constantly, and they are sometimes the only tool for the job. Start with the problem they solve. A file that leans on ambient names it never pulled in fails to resolve them:

```console runnable
$ mkdir -p ~/lab/ambient-and-global-types/triple

$ cd ~/lab/ambient-and-global-types/triple

$ cat > ambient.d.ts <<'EOF'
declare function emit(event: string): void

declare const RELEASE: string
EOF

$ cat > start.ts <<'EOF'
emit("boot " + RELEASE)
EOF

$ tsc --noEmit start.ts
start.ts(1,1): error TS2304: Cannot find name 'emit'.
start.ts(1,16): error TS2304: Cannot find name 'RELEASE'.
```

The declarations are right there in `ambient.d.ts`, but compiling `start.ts` by itself never loads that file, so `emit` and `RELEASE` are unknown. You saw in [[typing-an-untyped-library]] that passing the `.d.ts` on the command line fixes this; a `path` directive fixes it from *inside* the file.

## path: include another file

`/// <reference path="..." />` tells the compiler to also include the named file, resolved relative to the file that holds the directive. Add one line to the top of `start.ts` and it compiles on its own:

```console runnable
$ cat > start.ts <<'EOF'
/// <reference path="./ambient.d.ts" />

emit("boot " + RELEASE)
EOF

$ tsc --noEmit start.ts

$ echo "exit $?"
exit 0
```

Silent, exit zero. The directive pulled `ambient.d.ts` into the compilation, so its global declarations are now in scope for `start.ts` without naming the file on the command line. This is exactly how one declaration file states "to understand me, you must also load that one" — a `.d.ts` that uses types from a sibling references it by path. It is a dependency edge written in a comment.

```quiz
id: tsd-path
question: "What does `/// <reference path=\"./shapes.d.ts\" />` at the top of a file do?"
options:
  - text: "It includes `shapes.d.ts` (resolved relative to this file) in the compilation, so its declarations are in scope here"
    correct: true
  - "It imports the default export of `shapes.d.ts`"
  - "It is an ordinary comment the compiler ignores"
  - "It copies the text of `shapes.d.ts` into the output JavaScript"
explain: "A `path` directive adds the referenced file to the program, resolved relative to the current file. It brings that file's declarations into scope without an `import` — the pre-module way one declaration file depends on another."
```

## types: depend on an @types package

`/// <reference types="..." />` names an ambient type *package* rather than a file — the `@types/...` packages from the next lesson. It is the per-file equivalent of adding that package to the `types` array in `tsconfig.json`. Here a tiny `@types/toast` sits in `node_modules`, declaring a global `toast`, and one directive opts this file into it:

```console runnable
$ cat > notify.ts <<'EOF'
/// <reference types="toast" />

toast("saved")
EOF

$ tsc --noEmit notify.ts

$ echo "exit $?"
exit 0
```

It resolves, even though nothing was passed on the command line and no `types` option was set. The directive is a request: "load the ambient declarations from the `toast` package." You will meet this most often inside declaration files that depend on another package's globals — a `.d.ts` for a library that assumes `@types/node` is present writes `/// <reference types="node" />` so its own types resolve. The next lesson, on `types` and `typeRoots`, covers the project-wide way to control the same thing.

## lib: pull in a built-in library

`/// <reference lib="..." />` adds one of the compiler's own built-in libraries — the same names you pass to the `lib` option — from inside a file. A file that needs an `esnext` API can ask for it directly:

```console runnable
$ cat > modern.ts <<'EOF'
/// <reference lib="esnext" />

const load = Array.fromAsync
void load
EOF

$ tsc --noEmit modern.ts

$ echo "exit $?"
exit 0
```

Without the directive, `Array.fromAsync` would be the `TS2550` from the last lesson; with it, the `esnext` library is added to this compilation and the method resolves. The built-in libraries are themselves built this way — `lib.es2023.d.ts` opens with a `lib` reference to `es2022`, which references `es2021`, and so on down the chain. You rarely need a `lib` directive in application code, where the `lib` option is the right place, but it is how the library files compose, and it is occasionally handy in a standalone `.d.ts`.

```quiz
id: tsd-placement
question: "Where must a triple-slash directive appear to take effect?"
options:
  - text: "At the very top of the file, before any statement — only comments and whitespace may precede it"
    correct: true
  - "Anywhere in the file, like a normal comment"
  - "At the bottom of the file, after the code it affects"
  - "Only inside a `declare global` block"
explain: "The compiler reads triple-slash directives only in the leading comment block. Once a statement (or even a non-directive comment that starts the code) appears, any later `/// <reference />` is treated as an ordinary comment and ignored."
```

## They are legacy, and that is fine

Triple-slash directives predate ES modules. In ordinary application code today, you reach a value by importing it and you configure the ambient world with `tsconfig.json` — `lib`, `types`, and `include` do the project-wide job that `reference` once did per file. So most code you write will never contain one. Where they survive is declaration files: a hand-written `.d.ts` that is not a module, and that depends on another file or another package's globals, still states that dependency with a directive, because it has no `import` to use and no `tsconfig.json` of its own. Recognize them, know the three forms, place them at the top — and prefer imports and config everywhere you have the choice. Namespaces, covered in [[namespaces]], are the other legacy feature you will meet in the same old `.d.ts` files.

```mistakes
- **Putting a directive below code.** A `/// <reference />` only works in the leading comment block. One statement above it and the compiler treats it as a plain comment and silently ignores it.
- **Confusing `path` and `types`.** `path` takes a file path relative to the current file; `types` takes a package name resolved from `node_modules/@types`. Swapping them gives a "cannot find" error.
- **Reaching for a directive where an import belongs.** In module code, import the value — the dependency is then visible to tools and bundlers. Save `reference` for declaration files that cannot import.
- **Expecting a directive to emit code.** Like every ambient construct, it only affects type-checking and which files are loaded. The runtime value still has to come from the referenced package or file.
```

## Practice

```task
id: tsd-add-path
title: Wire a declaration file with a path directive
goal: |
  Work in `~/lab/ambient-and-global-types/triple-task`. A `shims.d.ts` declares a global `FEATURE_FLAGS` (a `Record<string, boolean>`), and `run.ts` uses it but does not pull it in, so compiling `run.ts` alone fails with `TS2304`. Add a `/// <reference path />` directive to the top of `run.ts` pointing at `./shims.d.ts`, so the single-file compile type-checks.

  A clean compile prints:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/triple-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/triple-task
  cat > /home/learner/lab/ambient-and-global-types/triple-task/shims.d.ts <<'EOF'
  declare const FEATURE_FLAGS: Record<string, boolean>
  EOF
  cat > /home/learner/lab/ambient-and-global-types/triple-task/run.ts <<'EOF'
  if (FEATURE_FLAGS.beta) {
    console.log("beta on")
  }
  EOF
hints:
  - 'The directive goes on the very first line, before the `if`.'
  - 'The path is relative to `run.ts`: `/// <reference path="./shims.d.ts" />`.'
  - 'Compile just the one file: `tsc --noEmit run.ts`.'
checks:
  - name: run.ts type-checks on its own with the directive
    run: cd /home/learner/lab/ambient-and-global-types/triple-task && tsc --noEmit run.ts && echo clean
    expect: clean
  - name: run.ts uses a path reference directive
    run: 'cd /home/learner/lab/ambient-and-global-types/triple-task && grep -q ''reference path'' run.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/triple-task
  cat > run.ts <<'EOF'
  /// <reference path="./shims.d.ts" />

  if (FEATURE_FLAGS.beta) {
    console.log("beta on")
  }
  EOF
  tsc --noEmit run.ts && echo clean
```

```task
id: tsd-add-lib
title: Pull in a library with a lib directive
goal: |
  Still in `~/lab/ambient-and-global-types/triple-task`, a `pipe.ts` uses `Array.fromAsync`, which is not in the default library, so it fails with `TS2550`. Add a `/// <reference lib="esnext" />` directive to the top of `pipe.ts` so the method resolves and the file type-checks.

  A clean compile prints:

  ```
  clean
  ```
folder: /home/learner/lab/ambient-and-global-types/triple-task
setup: |
  mkdir -p /home/learner/lab/ambient-and-global-types/triple-task
  cat > /home/learner/lab/ambient-and-global-types/triple-task/pipe.ts <<'EOF'
  const gathered = Array.fromAsync(feed())

  async function* feed() {
    yield 1
  }

  void gathered
  EOF
hints:
  - 'The directive is `/// <reference lib="esnext" />` on the first line.'
  - '`Array.fromAsync` lives in the `esnext` library, which the default set does not include.'
  - 'Compile with `tsc --noEmit pipe.ts`.'
checks:
  - name: pipe.ts type-checks with the lib directive
    run: cd /home/learner/lab/ambient-and-global-types/triple-task && tsc --noEmit pipe.ts && echo clean
    expect: clean
  - name: pipe.ts uses a lib reference directive
    run: 'cd /home/learner/lab/ambient-and-global-types/triple-task && grep -q ''reference lib'' pipe.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/ambient-and-global-types/triple-task
  cat > pipe.ts <<'EOF'
  /// <reference lib="esnext" />

  const gathered = Array.fromAsync(feed())

  async function* feed() {
    yield 1
  }

  void gathered
  EOF
  tsc --noEmit pipe.ts && echo clean
```
