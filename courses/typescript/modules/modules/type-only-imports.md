---
id: type-only-imports
title: "Type-only imports"
summary: "An import used only as a type can be marked `import type`, and the compiler then erases it from the emitted JavaScript. This lesson writes the `import type`, `export type` and inline `type` forms and reads the output to watch a type import vanish. It then shows why the `verbatimModuleSyntax` setting insists on the marker, so a tool that compiles one file at a time never has to guess whether a name is a type or a value."
minutes: 25
objectives:
  - "Import a type with `import type` and export one with `export type`"
  - "Mark a single name inside a mixed import with the inline `type` modifier"
  - "Read the emitted JavaScript and see a type-only import erased"
  - "Explain why `verbatimModuleSyntax` requires the `type` marker"
  - "Recognize and fix the `TS1484` and `TS1205` errors it produces"
sources:
  - title: "TypeScript Handbook: Type-Only Imports and Exports"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#type-only-imports-and-exports
  - title: "TSConfig Reference: verbatimModuleSyntax"
    url: https://www.typescriptlang.org/tsconfig/#verbatimModuleSyntax
  - title: "TypeScript 3.8 release notes: Type-Only Imports and Exports"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-8.html#type-only-imports-and-export
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: docs
    note: "The general modules chapter. This lesson covers the one question types add to importing, whether the import survives into the output or is erased."
  - title: "TSConfig Reference: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
    kind: reference
    note: "The related setting for single-file transpilers. Like `verbatimModuleSyntax`, it reports a plain re-export of a type as `TS1205`."
---

## A type you import but never run

A type does not exist at runtime, because an interface is erased when TypeScript compiles to JavaScript. When you import something only to annotate with it, the import carries nothing the running program needs, and TypeScript lets you say so with `import type`:

```console runnable
$ mkdir -p ~/lab/modules/typeonly

$ cd ~/lab/modules/typeonly

$ cat > types.ts <<'EOF'
export interface User {
  id: number
  name: string
}

export const VERSION = "1.0"
EOF

$ cat > app.ts <<'EOF'
import type { User } from "./types"
import { VERSION } from "./types"

const u: User = { id: 2, name: "Lin" }
console.log(u.name, VERSION)
EOF

$ tsx app.ts
Lin 1.0
```

`app.ts` imports `User` with `import type`, a promise that the name is used only in type positions. It imports `VERSION` with a plain `import`, because `VERSION` is a value the program reads at runtime. The program runs the same either way, and the difference shows up in the compiled output.

## Watch the type import disappear

Compile `app.ts` to JavaScript and read what the compiler emitted:

```console runnable
$ tsc --target es2022 --module esnext --moduleResolution bundler app.ts

$ cat app.js
import { VERSION } from "./types";
const u = { id: 2, name: "Lin" };
console.log(u.name, VERSION);
```

The `import type { User }` line is gone. Only the value import, `import { VERSION }`, survives, because `VERSION` is a runtime binding and `User` was a type. The emitted JavaScript imports what it uses and nothing more. A type-only import adds no runtime dependency, so no module is loaded only to satisfy a type annotation.

You do not need two separate lines. The inline `type` modifier marks one name inside a mixed import:

```console runnable
$ cat > inline.ts <<'EOF'
import { type User, VERSION } from "./types"

const u: User = { id: 1, name: "Ada" }
console.log(u.name, VERSION)
EOF

$ tsc --target es2022 --module esnext --moduleResolution bundler inline.ts

$ cat inline.js
import { VERSION } from "./types";
const u = { id: 1, name: "Ada" };
console.log(u.name, VERSION);
```

One import statement gives the same result. `type User` is stripped and `VERSION` stays. `export type` does the same for exports. `export type { User } from "./types"` forwards a type without emitting a runtime re-export, which is how a barrel passes types along without loading any code for them.

```quiz
id: to-what-erases
question: "What does `import type { User } from \"./types\"` leave in the emitted JavaScript?"
options:
  - text: "Nothing, because the whole import is erased and a type has no runtime presence"
    correct: true
  - "An empty `import \"./types\"`, kept for its side effects"
  - "`import { User } from \"./types\"`, unchanged"
  - "A `require(\"./types\")` call"
explain: "A type-only import is removed entirely from the output. It exists only to tell the compiler where a type comes from, and the running program neither needs nor loads it."
```

## Why verbatimModuleSyntax wants the marker

`tsc` sees every file in the program. It can tell that `User` is a type, and it erases even a plain `import { User }` as long as the file never uses `User` as a value. Not every tool works that way. `tsx`, esbuild and Babel compile each file on its own, with no view of the files it imports. They follow the same rule for imports and drop one whose names are never used as values. A re-export is different, because forwarding a name says nothing about whether the name is a type.

In a folder whose `package.json` makes `.ts` files ES modules, forward both names from `types.ts` and import them through the forwarding file:

```console runnable
$ mkdir -p ~/lab/modules/typeonly/esm

$ cd ~/lab/modules/typeonly/esm

$ echo '{ "type": "module" }' > package.json

$ cp ../types.ts .

$ cat > forward.ts <<'EOF'
export { User, VERSION } from "./types"
EOF

$ cat > main.ts <<'EOF'
import { type User, VERSION } from "./forward"

const u: User = { id: 3, name: "Kai" }
console.log(u.name, VERSION)
EOF

$ tsc --noEmit main.ts

$ tsx main.ts
```
```text
SyntaxError: The requested module './types' does not provide an export named 'User'
```

`tsc` accepts the program, because it can see that `User` is an interface. `tsx` compiled `forward.ts` alone and kept `User` in the re-export, since nothing in that file says what `User` is. Node then asked `types.ts` for a runtime export named `User` and found none. Without the `package.json`, `tsx` would run these files as CommonJS, and the broken re-export would go unnoticed.

The `verbatimModuleSyntax` setting removes the guessing. An import or export without the `type` marker stays in the output exactly as written, and one with the marker is erased, so no tool has to work anything out. In exchange, every name used only as a type must be marked. Turn the setting on and a plain import of a type is an error:

```console runnable
$ cat > bad.ts <<'EOF'
import { User, VERSION } from "./types"

const u: User = { id: 1, name: "Ada" }
console.log(u.name, VERSION)
EOF

$ tsc --noEmit --verbatimModuleSyntax bad.ts
bad.ts(1,10): error TS1484: 'User' is a type and must be imported using a type-only import when 'verbatimModuleSyntax' is enabled.
```

`TS1484` names the fix. `User` is a type, so mark it, either on its own `import type` line or with the inline `type` modifier, and the error clears:

```console runnable
$ cat > good.ts <<'EOF'
import { type User, VERSION } from "./types"

const u: User = { id: 1, name: "Ada" }
console.log(u.name, VERSION)
EOF

$ tsc --noEmit --verbatimModuleSyntax good.ts

$ echo "exit $?"
exit 0
```

The same setting catches the re-export that broke `tsx` earlier. Mark `User` with `export type`, keep `VERSION` as a value export, and the program runs:

```console runnable
$ tsc --noEmit --verbatimModuleSyntax forward.ts
forward.ts(1,10): error TS1205: Re-exporting a type when 'verbatimModuleSyntax' is enabled requires using 'export type'.

$ cat > forward.ts <<'EOF'
export type { User } from "./types"
export { VERSION } from "./types"
EOF

$ tsc --noEmit --verbatimModuleSyntax forward.ts

$ tsx main.ts
Kai 1.0
```

With the markers in place, a single-file tool knows to drop `User` and keep `VERSION` without opening any other file. That predictability is why many projects turn `verbatimModuleSyntax` on, and `tsc --init` includes it in the config it writes.

```quiz
id: to-verbatim-why
question: "Why does `verbatimModuleSyntax` force you to mark type-only imports?"
options:
  - text: "So a single-file transpiler can erase type imports without analyzing the whole program to tell types from values"
    correct: true
  - "To make imports load faster at runtime"
  - "Because `tsc` cannot tell types from values"
  - "To forbid importing types altogether"
explain: "`tsc` can work out which imports are types because it sees every file. Single-file tools compile each file in isolation and cannot. The `type` marker says it explicitly, so every tool erases the right imports."
```

```mistakes
- **Expecting `import type` to load the module.** A type-only import is erased, so it never runs the module's top-level code. If you need a module's side effects, import it for real, as in `import "./setup"`.
- **Using `import type` for a value.** Read a type-only binding at runtime and `tsc` reports `TS1361`, which says the name cannot be used as a value. `import type` is for names used only in type positions.
- **Silencing `TS1484` by turning `verbatimModuleSyntax` off.** The setting keeps erasure predictable for every tool that compiles your files. Mark the import with `type` instead of disabling the check.
- **Forgetting `export type` in a barrel that forwards types.** A plain `export { T } from` of a type is `TS1205` under `verbatimModuleSyntax`, and a single-file tool keeps it as a runtime re-export that fails. Use `export type { T } from`.
```

## Practice

```task
id: to-mark-the-type
title: Mark a type import so it erases
goal: |
  Work in `~/lab/modules/marker`. Write `shape.ts`, which exports an interface `Point { x: number; y: number }` and a const `ORIGIN_LABEL = "origin"`. Then write `plot.ts`, which imports `Point` with a type-only import and `ORIGIN_LABEL` as a value, builds a `Point` and prints:

  ```
  origin 0 0
  ```

  Compile it with `tsc --target es2022 --module esnext --moduleResolution bundler plot.ts` and confirm that the emitted `plot.js` has no import of `Point`. Only the value import remains.
setup: |
  mkdir -p /home/learner/lab/modules/marker
hints:
  - 'Use `import type { Point } from "./shape"` on its own line, or the inline `{ type Point, ORIGIN_LABEL }` form.'
  - 'Print with `console.log(ORIGIN_LABEL, p.x, p.y)`.'
  - 'After compiling, `grep Point plot.js` should find nothing.'
checks:
  - name: It prints the label and coordinates
    run: cd /home/learner/lab/modules/marker && tsx plot.ts
    expect: 'origin 0 0'
  - name: The emitted JavaScript has no Point import
    run: cd /home/learner/lab/modules/marker && tsc --target es2022 --module esnext --moduleResolution bundler plot.ts && grep -q Point plot.js && echo found || echo erased
    expect: erased
solution: |
  cd ~/lab/modules/marker
  cat > shape.ts <<'EOF'
  export interface Point {
    x: number
    y: number
  }

  export const ORIGIN_LABEL = "origin"
  EOF
  cat > plot.ts <<'EOF'
  import { type Point, ORIGIN_LABEL } from "./shape"

  const p: Point = { x: 0, y: 0 }
  console.log(ORIGIN_LABEL, p.x, p.y)
  EOF
  tsx plot.ts
  tsc --target es2022 --module esnext --moduleResolution bundler plot.ts
  cat plot.js
```

```task
id: to-fix-ts1484
title: Fix a verbatimModuleSyntax error
goal: |
  Work in `~/lab/modules/verbatim`. Write `model.ts`, which exports an interface `Account { owner: string }` and a const `KIND = "savings"`. Then write `broken.ts`, which imports both with one plain import and uses `Account` as a type. Confirm that it fails under `verbatimModuleSyntax` with `TS1484`, then fix it in place so `tsc --noEmit --verbatimModuleSyntax broken.ts` prints nothing.
setup: |
  mkdir -p /home/learner/lab/modules/verbatim
hints:
  - 'First write the plain `import { Account, KIND } from "./model"` and run the check to see `TS1484`.'
  - 'Fix by marking `Account`: `import { type Account, KIND } from "./model"`.'
  - 'A clean `tsc --noEmit` prints nothing and exits 0.'
checks:
  - name: The fixed file passes the verbatim check
    run: cd /home/learner/lab/modules/verbatim && tsc --noEmit --verbatimModuleSyntax broken.ts && echo clean
    expect: clean
  - name: Account is imported as a type
    run: cd /home/learner/lab/modules/verbatim && grep -qE 'type Account' broken.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/verbatim
  cat > model.ts <<'EOF'
  export interface Account {
    owner: string
  }

  export const KIND = "savings"
  EOF
  cat > broken.ts <<'EOF'
  import { type Account, KIND } from "./model"

  const a: Account = { owner: "Ada" }
  console.log(a.owner, KIND)
  EOF
  tsc --noEmit --verbatimModuleSyntax broken.ts && echo clean
```
