---
id: triple-slash-directives
title: "Triple-slash directives"
summary: "A triple-slash directive is a one-line comment at the top of a file, `/// <reference ... />`, that the compiler reads as an instruction. It comes in three forms. `path` includes another file, `types` loads an `@types` package and `lib` adds a built-in library. This lesson triggers the `TS2304` error that a file gets when it relies on ambient names that it never loaded. It fixes the error with each of the three directives and explains where directives still belong now that modules and `tsconfig.json` exist."
minutes: 25
objectives:
  - "Include a declaration file from another with `/// <reference path />`"
  - "Depend on an `@types` package with `/// <reference types />`"
  - "Add a built-in library to one file with `/// <reference lib />`"
  - "Place a directive at the top of the file, before any statement"
  - "Know that directives are a legacy tool, kept for `.d.ts` files and rare cases"
sources:
  - title: "TypeScript Handbook: Triple-Slash Directives"
    url: https://www.typescriptlang.org/docs/handbook/triple-slash-directives.html
  - title: "TSConfig Reference: types"
    url: https://www.typescriptlang.org/tsconfig/#types
  - title: "TSConfig Reference: lib"
    url: https://www.typescriptlang.org/tsconfig/#lib
resources:
  - title: "TypeScript Handbook: Triple-Slash Directives, reference path"
    url: https://www.typescriptlang.org/docs/handbook/triple-slash-directives.html#-reference-path-
    kind: docs
    note: "The reference for all three forms, including the rule that a directive must come before any statement. [[modules]] and [[tsconfig-in-depth]] cover the modern replacements, which are imports and `tsconfig.json`."
  - title: "GitHub: DefinitelyTyped"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped
    kind: reference
    note: "The source of the `@types` packages that a `types` directive names. [[typing-an-untyped-library]] covers using one for an untyped library."
---

## A comment the compiler obeys

The compiler ignores most `//` comments. A *triple-slash directive* is the exception. It is a comment that begins with three slashes and holds one self-closing XML tag, placed at the top of a file, and the compiler reads it as an instruction. There are three forms, and each says that this file also needs something that is not an import:

- `/// <reference path="./other.d.ts" />` includes another file in the compilation.
- `/// <reference types="node" />` loads an `@types` package.
- `/// <reference lib="esnext" />` adds a built-in library.

They come from the time before ES modules, but they have not gone away. Declaration files use them often, and sometimes they are the only tool for the job. Start with the problem that they solve. A file that relies on ambient names that it never loaded cannot resolve them:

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

The declarations are in `ambient.d.ts`, but compiling `start.ts` by itself never loads that file, so `emit` at `(1,1)` and `RELEASE` at `(1,16)` are unknown. [[typing-an-untyped-library]] showed that passing the `.d.ts` on the command line fixes this. A `path` directive fixes it from inside the file.

## path: include another file

`/// <reference path="..." />` tells the compiler to also include the named file, resolved relative to the file that holds the directive. Add one line to the top of `start.ts`, and it compiles on its own:

```console runnable
$ cat > start.ts <<'EOF'
/// <reference path="./ambient.d.ts" />

emit("boot " + RELEASE)
EOF

$ tsc --noEmit start.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with status 0. The directive added `ambient.d.ts` to the compilation, so its global declarations are in scope for `start.ts` without naming the file on the command line. This is how one declaration file says that it needs another. A `.d.ts` that uses types from a file next to it references that file by path. It is a dependency written in a comment.

```quiz
id: tsd-path
question: "What does `/// <reference path=\"./shapes.d.ts\" />` at the top of a file do?"
options:
  - text: "It includes `shapes.d.ts` in the compilation, resolved relative to this file, so its declarations are in scope here"
    correct: true
  - "It imports the default export of `shapes.d.ts`, because a directive is a short form of `import`"
  - "Nothing, because the compiler ignores every comment"
  - "It copies the text of `shapes.d.ts` into the output JavaScript, because the directive inlines the file"
explain: "A `path` directive adds the referenced file to the program, resolved relative to the current file. It brings the declarations of that file into scope without an `import`. It is the way that one declaration file depended on another before modules."
```

## types: depend on an @types package

`/// <reference types="..." />` names an ambient type package instead of a file, such as the `@types` packages that [[typing-an-untyped-library]] installed. It does for one file what the `types` array in `tsconfig.json` does for a project. Make a small `@types/toast` package in `node_modules` that declares a global `toast`, and use it without a directive first:

```console runnable
$ mkdir -p node_modules/@types/toast

$ cat > node_modules/@types/toast/index.d.ts <<'EOF'
declare function toast(message: string): void
EOF

$ cat > notify.ts <<'EOF'
toast("saved")
EOF

$ tsc --noEmit notify.ts
notify.ts(1,1): error TS2304: Cannot find name 'toast'.
```

The package is on disk, but the compiler does not load an `@types` package unless something asks for it, so `toast` at `(1,1)` has no declaration. The next lesson explains that default. One directive asks for the package:

```console runnable
$ cat > notify.ts <<'EOF'
/// <reference types="toast" />

toast("saved")
EOF

$ tsc --noEmit notify.ts

$ echo "exit $?"
exit 0
```

The name resolves, even though nothing else was passed on the command line and no `types` option was set. The directive asks the compiler to load the ambient declarations from the `toast` package. You will meet this most often inside declaration files that depend on the globals of another package. A `.d.ts` for a library that assumes `@types/node` is present writes `/// <reference types="node" />` so that its own types resolve. The next lesson, on `types` and `typeRoots`, covers the way to control the same thing for a whole project.

## lib: pull in a built-in library

`/// <reference lib="..." />` adds one of the built-in libraries of the compiler from inside a file. It takes the same names that the `lib` option takes. A file that needs an `esnext` API can ask for it directly:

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

Without the directive, `Array.fromAsync` would be the `TS2550` error from the last lesson. With it, the `esnext` library is added to this compilation, and the method resolves. The built-in libraries are built the same way. After its license comment, `lib.es2023.d.ts` starts with `/// <reference lib="es2022" />`, and each older edition references the one before it. You rarely need a `lib` directive in application code, where the `lib` option is the right place. It is how the library files fit together, and it sometimes helps in a standalone `.d.ts`.

## Directives go at the top

A directive works only at the top of a file. Comments, including other directives, may come before it, but code may not. Move the `types` directive below a statement, and the compiler reads it as an ordinary comment:

```console runnable
$ cat > late.ts <<'EOF'
const label = "saved"
/// <reference types="toast" />

toast(label)
EOF

$ tsc --noEmit late.ts
late.ts(4,1): error TS2304: Cannot find name 'toast'.
```

The compiler gives no warning about the directive itself. It skips the line, so `toast` at `(4,1)` has no declaration again.

```quiz
id: tsd-placement
question: "Where must a triple-slash directive appear to take effect?"
options:
  - text: "At the top of the file, before any statement, because only comments may come before it"
    correct: true
  - "Anywhere in the file, because the compiler scans every comment"
  - "At the bottom of the file, because it applies to the code above it"
  - "Inside a `declare global` block, because directives are global"
explain: "A triple-slash directive may come after other comments, including other directives, but not after a statement. Below the first statement, a `/// <reference />` line is an ordinary comment, and the compiler ignores it without a warning."
```

## Directives are legacy, and that is fine

Triple-slash directives are older than ES modules. In application code today, you reach a value by importing it, and you configure the ambient names with `tsconfig.json`. The `lib`, `types` and `include` options do for the whole project what `reference` once did for each file. So most code that you write will never contain one. Directives survive in declaration files. A hand-written `.d.ts` that is not a module, and that depends on another file or on the globals of another package, still states that dependency with a directive. It has no `import` to use and no `tsconfig.json` of its own. Recognize the three forms, place them at the top, and prefer imports and config wherever you have the choice. [[namespaces]] covers namespaces, the other legacy feature that you will meet in the same old `.d.ts` files.

```mistakes
- **Putting a directive below code.** A `/// <reference />` works only before the first statement. Below it, the compiler treats the line as a plain comment and ignores it without a warning.
- **Confusing `path` and `types`.** `path` takes a file path relative to the current file. `types` takes a package name that the compiler resolves from `node_modules/@types`. Swapping them gives a "cannot find" error.
- **Reaching for a directive where an import belongs.** In module code, import the value, so that tools and bundlers can see the dependency. Save `reference` for declaration files that cannot import.
- **Expecting a directive to emit code.** Like every ambient construct, it affects only type-checking and which files are loaded. The runtime value still has to come from the referenced package or file.
```

## Practice

```task
id: tsd-add-path
title: Wire a declaration file with a path directive
goal: |
  Work in `~/lab/ambient-and-global-types/triple-task`. The setup writes a `shims.d.ts` that declares a global `FEATURE_FLAGS`, a `Record<string, boolean>`, and a `run.ts` that uses it without loading it, so compiling `run.ts` alone fails with `TS2304`. Add a `/// <reference path />` directive to the top of `run.ts` that points at `./shims.d.ts`.

  One check runs `tsc --noEmit run.ts`, which must report no errors. Another looks for `reference path` in `run.ts`.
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
  - 'The path is relative to `run.ts`, as in `/// <reference path="./shims.d.ts" />`.'
  - 'Compile only the one file with `tsc --noEmit run.ts`.'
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
  Work in `~/lab/ambient-and-global-types/triple-task`. The setup writes a `pipe.ts` that uses `Array.fromAsync`, which is not in the default library, so it fails with `TS2550`. Add a `/// <reference lib="esnext" />` directive to the top of `pipe.ts` so that the method resolves.

  One check runs `tsc --noEmit pipe.ts`, which must report no errors. Another looks for `reference lib` in `pipe.ts`.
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
