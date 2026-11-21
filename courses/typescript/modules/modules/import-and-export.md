---
id: import-and-export
title: "import and export"
summary: "A TypeScript file is a module the moment it uses `import` or `export`, and each module has its own private scope. Nothing leaks out until you export it, and nothing comes in until you import it. This lesson exports named bindings and a default from one file and imports them into another with the named, default, renamed and namespace forms. It runs the result and reads the error you get when you ask for a name a module never exported."
minutes: 25
objectives:
  - "Export named bindings with `export` and import them with `import { ... }`"
  - "Export one default per file with `export default` and import it under any name"
  - "Rename an import with `as` and pull a whole module in with `import * as`"
  - "Run a multi-file program with `tsx`"
  - "Recognize the `TS2724` error for importing a name that was never exported"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "MDN: export"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/export
  - title: "MDN: import"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/import
resources:
  - title: "MDN: JavaScript modules"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Modules
    kind: docs
    note: "The runtime guide to ES modules, including why each file is its own scope. TypeScript adds types on top of this system."
  - title: "TypeScript Handbook: ES Module Syntax"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#es-module-syntax
    kind: reference
    note: "The reference for every form in this lesson, from named and default exports to renaming with `as` and the namespace import."
---

## A file is a module

Every program so far has lived in one file. Real programs are split across many, and the thing that splits them is the *module*. In TypeScript, a file becomes a module the moment it contains a top-level `import` or `export`. A module has its own private scope, so a `const` you declare at the top of a module is invisible to every other file. Nothing escapes unless you export it, and no other module's values reach you unless you import them.

Start with a file that exports. The `export` keyword in front of a declaration makes that binding part of the module's public surface:

```console runnable
$ mkdir -p ~/lab/modules/imports

$ cd ~/lab/modules/imports

$ cat > math.ts <<'EOF'
export const PI = 3.14159

export function area(radius: number): number {
  return PI * radius * radius
}
EOF
```

`math.ts` exports two *named* bindings, the constant `PI` and the function `area`. `PI` is used inside `area` and is also exported on its own, so a name can be used inside the module and exported at the same time. Anything in the file without `export` would stay private to `math.ts`.

## Importing named bindings

Another file reaches those exports with an `import` statement naming them in braces. Write a `main.ts` beside `math.ts` and run it:

```console runnable
$ cat > main.ts <<'EOF'
import { PI, area } from "./math"

console.log(PI)
console.log(area(10))
EOF

$ tsx main.ts
3.14159
314.159
```

The names in the braces must match the exported names exactly. The path `"./math"` is relative, because the leading `./` means a file next to this one, and you leave the `.ts` extension off. The program runs with `tsx`, the TypeScript runner installed in this sandbox. It runs a `.ts` file and every file it imports in one step, but it does not type-check them, so `tsc --noEmit` is still your check.

Plain `node` cannot run this program. Node looks for the exact path in the import, and there is no file called `math`:

```console runnable
$ node main.ts
```
```text
Error [ERR_MODULE_NOT_FOUND]: Cannot find module '/home/learner/lab/modules/imports/math' imported from /home/learner/lab/modules/imports/main.ts
```

Writing `"./math.ts"` would satisfy Node, but `tsc` rejects a `.ts` extension in an import path by default, with `TS5097`. `tsx` accepts either form, which is why these lessons use it for programs that span several files. [[module-resolution]] shows how a project settles the question in its configuration.

Ask for a name the module does not export and the compiler stops you before anything runs:

```console runnable
$ cat > typo.ts <<'EOF'
import { Area } from "./math"
console.log(Area)
EOF

$ tsc --noEmit typo.ts
typo.ts(1,10): error TS2724: '"./math"' has no exported member named 'Area'. Did you mean 'area'?
```

`TS2724` is the compiler catching a mismatched import, and it suggests the name you probably meant, the exported `area` instead of `Area`. An import is checked against the real exports of the target file, so a renamed or deleted export breaks its importers at compile time instead of at runtime. Ask for a name that is nowhere close to a real export, such as `Zebra`, and you get the plainer `TS2305`, which says the module has no exported member of that name and suggests nothing.

```quiz
id: ie-what-is-module
question: "When does a TypeScript file become a module with its own scope?"
options:
  - text: "As soon as it contains a top-level `import` or `export`"
    correct: true
  - "Always, because every `.ts` file is a module"
  - "Only when it has the `.mts` extension, never as a `.ts` file"
  - "Only when another file imports it"
explain: "A file is a module the moment it has a top-level `import` or `export`. Without either, it is a global script whose top-level names share one scope, the subject of the module-versus-script lesson."
```

## One default per file

Alongside named exports, a module may have a single *default* export. You mark it with `export default`, and the importer gives it any name it likes, with no braces:

```console runnable
$ cat > logger.ts <<'EOF'
export default function log(msg: string): void {
  console.log(`[log] ${msg}`)
}

export const LEVEL = "info"
EOF

$ cat > app.ts <<'EOF'
import whatever, { LEVEL } from "./logger"

whatever("starting up")
console.log(LEVEL)
EOF

$ tsx app.ts
[log] starting up
info
```

Two things happen in that import line. `whatever`, a name this file chose freely, binds to the default export. A default has no name of its own at the import site, so the importer names it. After it, `{ LEVEL }` pulls in a named export in the same statement. A file may have at most one default and any number of named exports. The default-vs-named lesson later in this module covers when to prefer one over the other.

## Renaming and namespace imports

Two more forms complete the basics. You can rename a named import with `as`, which avoids a collision when two modules export the same name:

```console runnable
$ cat > renamed.ts <<'EOF'
import { area as circleArea } from "./math"
console.log(circleArea(1))
EOF

$ tsx renamed.ts
3.14159
```

You can also pull a whole module in as a single *namespace* object with `import * as`, and reach each export as a property:

```console runnable
$ cat > star.ts <<'EOF'
import * as math from "./math"

console.log(math.PI)
console.log(math.area(1))
EOF

$ tsx star.ts
3.14159
3.14159
```

`import * as math` gathers every named export of `math.ts` under one `math` object. It is handy when a module has many exports and you want them grouped behind a clear prefix. Naming the few you need is more common, though, and it shows exactly what the file uses.

```quiz
id: ie-default-name
question: "A module does `export default function log(...) {}`. How does an importer bring it in?"
options:
  - text: "With any name and no braces, as `import log from \"./logger\"` or `import anything from \"./logger\"`"
    correct: true
  - "With braces matching the name, as `import { log } from \"./logger\"`"
  - "Only as `import { default } from \"./logger\"`, with the keyword in braces"
  - "It cannot be imported, only re-exported"
explain: "A default export is imported without braces, under a name the importer chooses. The name at the import site does not have to match the function's name, because the export's name is `default`, not `log`."
```

```mistakes
- **Forgetting the `./` on a relative path.** `import { x } from "math"` looks for a package named `math` in `node_modules`, not the file beside you, and `tsc` reports `TS2307`, "Cannot find module 'math'". A local file needs the leading `./` or `../`.
- **Putting a default export in braces.** `import { log } from "./logger"` asks for a named export called `log`, and a default is imported with no braces. The compiler reports `TS2614` and suggests `import log from "./logger"` instead.
- **Expecting an un-exported binding to be reachable.** A `const` with no `export` is private to its file. If an import cannot find it, check that the source exports it.
- **Writing the `.ts` extension in a `tsc`-checked import.** By default `tsc` rejects `"./math.ts"` with `TS5097`, so these lessons import `"./math"` and run the program with `tsx`. Plain `node` needs the extension, which is why it cannot run them. [[module-resolution]] returns to the question.
```

## Practice

```task
id: ie-two-files
title: Split a greeter across two files
goal: |
  Work in `~/lab/modules/greeter`. Write two files:

  - `names.ts` that exports a named `const TEAM = "switchyard"` and a named function `greet(who: string): string` returning `"hello, " + who`.
  - `run.ts` that imports both and prints:

  ```
  hello, switchyard
  ```

  by calling `greet(TEAM)`.
setup: |
  mkdir -p /home/learner/lab/modules/greeter
hints:
  - 'Put `export` in front of both the `const` and the `function` in `names.ts`.'
  - 'Import with `import { TEAM, greet } from "./names"`, with no `.ts` on the path.'
  - 'Run it with `tsx run.ts`.'
checks:
  - name: It prints the greeting built from both imports
    run: cd /home/learner/lab/modules/greeter && tsx run.ts
    expect: 'hello, switchyard'
  - name: The names module exports both bindings
    run: cd /home/learner/lab/modules/greeter && grep -qE 'export const TEAM' names.ts && grep -qE 'export function greet' names.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/greeter
  cat > names.ts <<'EOF'
  export const TEAM = "switchyard"

  export function greet(who: string): string {
    return "hello, " + who
  }
  EOF
  cat > run.ts <<'EOF'
  import { TEAM, greet } from "./names"
  console.log(greet(TEAM))
  EOF
  tsx run.ts
```

```task
id: ie-default-export
title: Export a default and import it under your own name
goal: |
  Still in `~/lab/modules/greeter`, add `banner.ts` with a default export, a function `banner(text: string): string` that returns `"=== " + text + " ==="`. Then write `show.ts`, which imports the default under the name `box` and prints:

  ```
  === hi ===
  ```
setup: |
  mkdir -p /home/learner/lab/modules/greeter
hints:
  - 'Mark it `export default function banner(...)`.'
  - 'Import with no braces and a name you choose, as in `import box from "./banner"`.'
  - 'Call `box("hi")` and log the result.'
checks:
  - name: The default import prints the boxed text
    run: cd /home/learner/lab/modules/greeter && tsx show.ts
    expect: '=== hi ==='
  - name: banner.ts uses a default export
    run: cd /home/learner/lab/modules/greeter && grep -qE 'export default' banner.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/greeter
  cat > banner.ts <<'EOF'
  export default function banner(text: string): string {
    return "=== " + text + " ==="
  }
  EOF
  cat > show.ts <<'EOF'
  import box from "./banner"
  console.log(box("hi"))
  EOF
  tsx show.ts
```
