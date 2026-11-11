---
id: emit-and-isolation
title: "Emit and isolation"
summary: "Most build pipelines no longer hand whole programs to `tsc` — a bundler like esbuild or swc, and TypeScript 7's own transpile path, convert one file at a time with no view of the others. Three flags make your code safe for that: `isolatedModules` forbids constructs a single-file transpiler cannot resolve, `verbatimModuleSyntax` makes import and export elision predictable, and `erasableSyntaxOnly` bans the TypeScript features that emit real runtime code. This lesson triggers each one, reads its error, and applies the fix that makes the file transpile cleanly."
minutes: 28
objectives:
  - "Explain why single-file transpilers need isolation guarantees"
  - "See `isolatedModules` require `export type` for a re-exported type (`TS1205`)"
  - "See `verbatimModuleSyntax` require a type-only import (`TS1484`)"
  - "See `erasableSyntaxOnly` reject enums and parameter properties (`TS1294`)"
  - "Apply the type-only and erasable-syntax fixes"
sources:
  - title: "TypeScript tsconfig reference: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
  - title: "TypeScript tsconfig reference: verbatimModuleSyntax"
    url: https://www.typescriptlang.org/tsconfig/#verbatimModuleSyntax
  - title: "TypeScript 5.8: erasableSyntaxOnly"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-8.html
---

## Why isolation matters

`tsc` sees your whole program at once — every file, every type — so it always knows whether `Account` is a type or a value and can emit accordingly. A single-file transpiler cannot. Tools like esbuild and swc, and TypeScript 7's own fast transpile-only path, convert each file alone, with no knowledge of the others. That is what makes them fast, but it means they have to decide each file's output from that file's text alone. Some TypeScript constructs are impossible to get right under that rule, and three flags exist to keep your code inside what a single-file transpiler can handle. Turn them on and the full compiler flags, ahead of time, anything that would break in a faster tool.

## isolatedModules and re-exported types

When a file re-exports something it imported, a single-file transpiler has to decide whether that name is a type (erased from the output) or a value (kept). It cannot look into the other file to find out. `isolatedModules` requires you to say which, by writing `export type` for a type:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/iso

$ cd ~/lab/tsconfig-in-depth/iso

$ cat > types.ts <<'EOF'
export interface Account {
  id: string
}
EOF

$ cat > reexport.ts <<'EOF'
import { Account } from "./types"
export { Account }
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "isolatedModules": true, "module": "esnext", "noEmit": true }, "files": ["types.ts", "reexport.ts"] }
EOF

$ tsc
reexport.ts(2,10): error TS1205: Re-exporting a type when 'isolatedModules' is enabled requires using 'export type'.
```

`Account` is an `interface` — a pure type with nothing at runtime — so a single-file transpiler looking only at `reexport.ts` cannot tell that `export { Account }` should be erased rather than emitted as a real export. `TS1205` makes you spell it out. The fix is to mark both the import and the export as type-only:

```console runnable
$ cat > reexport.ts <<'EOF'
import type { Account } from "./types"
export type { Account }
EOF

$ tsc

$ echo "exit $?"
exit 0
```

Now the intent is explicit in the file itself: `Account` is a type, both lines erase, and any transpiler produces the same output `tsc` would.

```quiz
id: emit-isolated-reexport
question: "Why does `isolatedModules` reject `export { Account }` when `Account` is an imported interface?"
options:
  - text: "A single-file transpiler cannot see into the other file to learn `Account` is a type, so you must write `export type` to make the erasure decidable from this file alone"
    correct: true
  - "`export` of an interface is always illegal in TypeScript"
  - "`isolatedModules` forbids re-exports entirely"
  - "The interface must be a class to be re-exported"
explain: "`isolatedModules` guarantees each file transpiles in isolation. A re-exported name's type-ness cannot be known without the other file, so the flag requires `export type` to state it locally."
```

## verbatimModuleSyntax and type-only imports

`verbatimModuleSyntax` is the stronger, more modern sibling. It makes the compiler emit imports and exports exactly as written — no silent elision — which again means a type you import for use only in type positions must be marked `type`, so the transpiler knows to drop it rather than emit a runtime `import`:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/verbatim

$ cd ~/lab/tsconfig-in-depth/verbatim

$ cat > model.ts <<'EOF'
export interface Account {
  id: string
}
export function makeId(): string {
  return "a1"
}
EOF

$ cat > app.ts <<'EOF'
import { Account, makeId } from "./model"

const a: Account = { id: makeId() }
console.log(a)
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "verbatimModuleSyntax": true, "module": "esnext", "noEmit": true }, "files": ["model.ts", "app.ts"] }
EOF

$ tsc
app.ts(1,10): error TS1484: 'Account' is a type and must be imported using a type-only import when 'verbatimModuleSyntax' is enabled.
```

The import mixes a type (`Account`) and a value (`makeId`) in one statement. Under `verbatimModuleSyntax` the compiler will not quietly strip the type for you; you mark it with an inline `type` modifier so the one import keeps the value and drops the type:

```console runnable
$ cat > app.ts <<'EOF'
import { type Account, makeId } from "./model"

const a: Account = { id: makeId() }
console.log(a)
EOF

$ tsc

$ echo "exit $?"
exit 0
```

The inline `type` keyword on `Account` tells every tool "this one is a type, erase it," while `makeId` stays a real runtime import. This is the recommended modern setting — it removes all the guesswork about which imports survive into the output.

## erasableSyntaxOnly bans runtime-emitting syntax

The last flag goes further still. Most of TypeScript is *erasable*: delete the type annotations and you have valid JavaScript. But a few old features — `enum`, parameter properties, and namespaces with runtime content — are not; they emit real JavaScript of their own. A single-file transpiler that only strips types cannot produce that code. `erasableSyntaxOnly` forbids those features so that erasing types is all any tool ever has to do:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/erase

$ cd ~/lab/tsconfig-in-depth/erase

$ cat > colors.ts <<'EOF'
enum Color {
  Red,
  Green,
  Blue,
}

class Box {
  constructor(private color: Color) {}
  describe() {
    return Color[this.color]
  }
}

console.log(new Box(Color.Green).describe())
export {}
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "erasableSyntaxOnly": true, "module": "esnext", "noEmit": true }, "files": ["colors.ts"] }
EOF

$ tsc
colors.ts(1,6): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
colors.ts(8,15): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.
```

Two features tripped it. The `enum Color` (line 1) compiles to a real runtime object, and the `constructor(private color: Color)` parameter property (line 8) secretly generates `this.color = color` — both are non-erasable. The fix is to write them as plain JavaScript shapes the compiler only needs to strip types from: a `const` object with an accompanying union type instead of the enum, and an explicit field with an ordinary constructor assignment instead of the parameter property.

```console runnable
$ cat > colors.ts <<'EOF'
const Color = {
  Red: 0,
  Green: 1,
  Blue: 2,
} as const
type Color = (typeof Color)[keyof typeof Color]

class Box {
  color: Color
  constructor(color: Color) {
    this.color = color
  }
  describe() {
    return this.color
  }
}

console.log(new Box(Color.Green).describe())
export {}
EOF

$ tsc

$ echo "exit $?"
exit 0
```

Now every construct in the file is pure type annotation plus plain JavaScript, so stripping the types is enough. This is the same style the module [[enums-and-const]] recommends on its own merits — `erasableSyntaxOnly` turns that preference into a rule the compiler enforces.

```quiz
id: emit-erasable
question: "What does `erasableSyntaxOnly` forbid, and why?"
options:
  - text: "Features like `enum` and parameter properties that emit real runtime code, so that stripping type annotations is all any transpiler has to do"
    correct: true
  - "All class syntax, because classes cannot be erased"
  - "Type annotations, which it replaces with runtime checks"
  - "Imports and exports, which must be type-only"
explain: "Most TypeScript is erasable — remove the types and you have JavaScript. `enum`, parameter properties, and runtime namespaces are not; they generate code. The flag bans them so a single-file transpiler only ever needs to erase types."
```

```mistakes
- **Thinking these flags change what `tsc` emits for correct code.** They do not. They reject constructs a single-file transpiler could not handle, so your code stays portable across build tools; well-formed modern code compiles unchanged.
- **Reaching for `enum` under `erasableSyntaxOnly`.** It is non-erasable and the flag rejects it. Use a `const` object plus a union type, which is more flexible anyway.
- **Mixing a type and a value in one import under `verbatimModuleSyntax` without marking the type.** Add the inline `type` modifier to the type name; the value stays a real import.
- **Assuming `isolatedModules` and `verbatimModuleSyntax` are the same.** They overlap, but `verbatimModuleSyntax` is stricter and covers more of the import/export surface. Modern projects prefer it.
```

## Practice

```task
id: emit-type-only-import
title: Make an import type-only
goal: |
  Work in `~/lab/tsconfig-in-depth/emit-task`. Under `verbatimModuleSyntax`, an
  `app.ts` fails with `TS1484` because it imports the type `User` as if it were a
  value. Fix the import so the type is marked type-only while the value `greet`
  stays a runtime import.

  After your fix, compiling should print:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/emit-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/emit-task
  cat > /home/learner/lab/tsconfig-in-depth/emit-task/lib.ts <<'EOF'
  export interface User {
    name: string
  }
  export function greet(u: User): string {
    return "hi " + u.name
  }
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/emit-task/app.ts <<'EOF'
  import { User, greet } from "./lib"

  const u: User = { name: "ada" }
  console.log(greet(u))
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/emit-task/tsconfig.json <<'EOF'
  { "compilerOptions": { "strict": true, "verbatimModuleSyntax": true, "module": "esnext", "noEmit": true }, "files": ["lib.ts", "app.ts"] }
  EOF
hints:
  - '`TS1484` means a type was imported as a value.'
  - 'Mark just the type with an inline modifier: `import { type User, greet } from "./lib"`.'
  - '`greet` is a real function, so it stays a plain import.'
checks:
  - name: The fixed import compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/emit-task && tsc && echo clean
    expect: clean
  - name: The type is marked type-only
    run: 'cd /home/learner/lab/tsconfig-in-depth/emit-task && grep -q ''type User'' app.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/tsconfig-in-depth/emit-task
  cat > app.ts <<'EOF'
  import { type User, greet } from "./lib"

  const u: User = { name: "ada" }
  console.log(greet(u))
  EOF
  tsc && echo clean
```

```task
id: emit-replace-enum
title: Replace an enum to satisfy erasableSyntaxOnly
goal: |
  Still in `~/lab/tsconfig-in-depth/emit-task`, a `status.ts` under
  `erasableSyntaxOnly` fails with `TS1294` because it uses an `enum`. Rewrite the
  `enum` as a `const` object with `as const` plus a matching union type, keeping
  the same member names, so the file compiles.

  Compiling `tsc -p erase.json` should print:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/emit-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/emit-task
  cat > /home/learner/lab/tsconfig-in-depth/emit-task/status.ts <<'EOF'
  enum Status {
    Open,
    Closed,
  }
  const current: Status = Status.Open
  console.log(current)
  export {}
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/emit-task/erase.json <<'EOF'
  { "compilerOptions": { "strict": true, "erasableSyntaxOnly": true, "module": "esnext", "noEmit": true }, "files": ["status.ts"] }
  EOF
hints:
  - 'Replace `enum Status { ... }` with `const Status = { Open: 0, Closed: 1 } as const`.'
  - 'Add `type Status = (typeof Status)[keyof typeof Status]` so the type name still works.'
  - 'Compile with `tsc -p erase.json`.'
checks:
  - name: The enum-free file compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/emit-task && tsc -p erase.json && echo clean
    expect: clean
  - name: The enum is gone
    run: cd /home/learner/lab/tsconfig-in-depth/emit-task && grep -q 'enum Status' status.ts && echo stillthere || echo removed
    expect: removed
solution: |
  cd ~/lab/tsconfig-in-depth/emit-task
  cat > status.ts <<'EOF'
  const Status = {
    Open: 0,
    Closed: 1,
  } as const
  type Status = (typeof Status)[keyof typeof Status]

  const current: Status = Status.Open
  console.log(current)
  export {}
  EOF
  tsc -p erase.json && echo clean
```
