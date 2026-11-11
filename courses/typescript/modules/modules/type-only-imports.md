---
id: type-only-imports
title: "Type-only imports"
summary: "When you import something only to use it as a type — an interface, a type alias — you can mark the import `import type`, and the compiler erases it completely from the emitted JavaScript rather than leaving a real runtime import behind. This lesson writes the `import type` and `export type` forms, the inline `{ type X, value }` modifier, reads the emitted JavaScript to see the type import vanish, and explains why the `verbatimModuleSyntax` setting insists you mark them — so a single-file transpiler never has to guess whether an import carries a value or only a type."
minutes: 25
objectives:
  - "Import a type with `import type`, and export one with `export type`"
  - "Mark a single name inside a mixed import with the inline `type` modifier"
  - "Read the emitted JavaScript and see a type-only import erased"
  - "Explain why `verbatimModuleSyntax` requires the `type` marker"
  - "Recognize and fix the `TS1484` error it produces"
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
    note: "The broad modules chapter. This lesson zooms in on the one wrinkle types add to importing: whether the import survives into the output or is erased."
  - title: "TSConfig Reference: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
    kind: reference
    note: "The related setting for single-file transpilers. It and `verbatimModuleSyntax` are why marking type imports matters once a tool other than `tsc` compiles your files one at a time."
---

## A type you import but never run

A type has no existence at runtime — an interface is erased when TypeScript compiles to JavaScript. So when you import something purely to annotate with it, the import is carrying nothing the running program needs. TypeScript lets you say so with `import type`:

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

`app.ts` imports `User` with `import type` — a promise that this name is used only in type positions — and `VERSION` with a plain `import`, because it is a real value read at runtime. The program runs the same either way. The difference shows up in the *output*.

## Watch the type import disappear

Compile `app.ts` to JavaScript and read what the compiler emitted:

```console runnable
$ tsc --target es2022 --module esnext --moduleResolution bundler app.ts

$ cat app.js
import { VERSION } from "./types";
const u = { id: 2, name: "Lin" };
console.log(u.name, VERSION);
```

The `import type { User }` line is **gone**. Only `import { VERSION }` — the value import — survives, because `VERSION` is a real runtime binding and `User` was a type that erased. The emitted JavaScript imports exactly what it uses and nothing more. That is the payoff: a type-only import adds no runtime dependency, no extra module loaded just to satisfy a type annotation.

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

Same result from one import statement: `type User` is stripped, `VERSION` stays. There is a matching `export type` for the other direction — `export type { User }` forwards a type without emitting a runtime re-export — which is how a barrel passes types along without dragging code with them.

```quiz
id: to-what-erases
question: "What does `import type { User } from \"./types\"` leave in the emitted JavaScript?"
options:
  - text: "Nothing — the whole import is erased, since a type has no runtime presence"
    correct: true
  - "An empty `import \"./types\"` for side effects"
  - "`import { User } from \"./types\"` unchanged"
  - "A `require(\"./types\")` call"
explain: "A type-only import is removed entirely from the output. It exists only to tell the compiler where a type comes from; the running program neither needs nor loads it."
```

## Why verbatimModuleSyntax wants the marker

`tsc` is clever enough to notice that `User` is only ever used as a type and erase a plain `import { User }` for you. But `tsc` is not the only tool that compiles TypeScript. A bundler like `tsx`, esbuild, or Babel often transpiles each file **on its own**, with no view of the other files — so when it sees `import { User } from "./types"`, it cannot know whether `User` is a type to erase or a value to keep. Guessing wrong either drops a needed import or keeps a dead one that loads a module for nothing.

The `verbatimModuleSyntax` setting removes the guessing by making the rule strict: an import used only as a type **must** say `type`, so every tool can erase exactly the `type` imports and keep the rest, verbatim, without analysis. Turn it on and a plain value import of a type is an error:

```console runnable
$ cat > bad.ts <<'EOF'
import { User, VERSION } from "./types"

const u: User = { id: 1, name: "Ada" }
console.log(u.name, VERSION)
EOF

$ tsc --noEmit --verbatimModuleSyntax bad.ts
bad.ts(1,10): error TS1484: 'User' is a type and must be imported using a type-only import when 'verbatimModuleSyntax' is enabled.
```

`TS1484` names the exact fix: `User` is a type, so mark it. Either split it onto an `import type` line or add the inline `type` modifier, and the error clears:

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

Clean. With the marker in place, any single-file transpiler knows to drop `User` and keep `VERSION` — no whole-program analysis required. That predictability is the whole reason modern TypeScript projects turn `verbatimModuleSyntax` on.

```quiz
id: to-verbatim-why
question: "Why does `verbatimModuleSyntax` force you to mark type-only imports?"
options:
  - text: "So a single-file transpiler can erase type imports without analyzing the whole program to tell types from values"
    correct: true
  - "To make imports load faster at runtime"
  - "Because `tsc` cannot tell types from values"
  - "To forbid importing types altogether"
explain: "`tsc` can infer which imports are types, but single-file tools compile each file in isolation and cannot. The `type` marker states it explicitly, so every tool erases exactly the right imports."
```

```mistakes
- **Thinking `import type` changes runtime behavior.** It does not run differently; it only controls what the compiler *emits*. A type-only import is erased, so the output carries no dependency on that module for the type.
- **Using `import type` for a value.** If you actually read the binding at runtime, a type-only import is an error (`TS1361`, the value is not available). `import type` is for names used solely in type positions.
- **Ignoring `TS1484` by turning `verbatimModuleSyntax` off.** The setting is on for a reason — predictable erasure under bundlers. Mark the import with `type` instead of disabling the check.
- **Forgetting `export type` on a type-forwarding barrel.** Under `verbatimModuleSyntax`, re-exporting a type with a plain `export { T } from` is the same error. Use `export type { T } from`.
```

## Practice

```task
id: to-mark-the-type
title: Mark a type import so it erases
goal: |
  Work in `~/lab/modules/marker`. Write `shape.ts` exporting an interface `Point { x: number; y: number }` and a const `ORIGIN_LABEL = "origin"`. Then `plot.ts` that imports `Point` as a **type-only** import and `ORIGIN_LABEL` as a value, builds a `Point`, and prints:

  ```
  origin 0 0
  ```

  Compile `plot.ts` with `tsc --target es2022 --module esnext --moduleResolution bundler plot.ts` and confirm the emitted `plot.js` contains **no** import of `Point` — only the value import remains.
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
  Work in `~/lab/modules/verbatim`. Write `model.ts` exporting an interface `Account { owner: string }` and a const `KIND = "savings"`. Then `broken.ts` that imports **both with a plain value import** and uses `Account` as a type. Confirm it fails under `verbatimModuleSyntax` with `TS1484`, then fix it in place so `tsc --noEmit --verbatimModuleSyntax broken.ts` is silent.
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
