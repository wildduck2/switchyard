---
id: emit-and-isolation
title: "Emit and isolation"
summary: "Most build pipelines no longer hand whole programs to `tsc`. A bundler such as esbuild or swc, and Node when it strips types, convert one file at a time with no view of the others. Three flags make your code safe for that. `isolatedModules` forbids constructs that a single-file transpiler cannot resolve, `verbatimModuleSyntax` makes it predictable which imports and exports are removed, and `erasableSyntaxOnly` bans the TypeScript features that emit real runtime code. This lesson triggers each one, reads its error and applies the fix that makes the file transpile cleanly."
minutes: 28
objectives:
  - "Explain why single-file transpilers need isolation guarantees"
  - "See `isolatedModules` require `export type` for a re-exported type with `TS1205`"
  - "See `verbatimModuleSyntax` require a type-only import with `TS1484`"
  - "See `erasableSyntaxOnly` reject enums and parameter properties with `TS1294`"
  - "Apply the fixes for type-only imports and erasable syntax"
sources:
  - title: "TSConfig Reference: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
  - title: "TSConfig Reference: verbatimModuleSyntax"
    url: https://www.typescriptlang.org/tsconfig/#verbatimModuleSyntax
  - title: "TypeScript 5.8 Release Notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-8.html
---

## Why isolation matters

`tsc` sees your whole program at once, every file and every type, so it always knows whether `Account` is a type or a value and can emit the right code. A single-file transpiler cannot. Tools such as esbuild and swc, and Node when it strips types, convert each file alone, with no knowledge of the others. That is what makes them fast, but it means that they must decide the output of each file from the text of that file alone. Some TypeScript constructs are impossible to get right under that rule, and three flags exist to keep your code inside what a single-file transpiler can handle. Turn them on, and the full compiler reports ahead of time anything that would break in a faster tool.

## isolatedModules and re-exported types

When a file re-exports something that it imported, a single-file transpiler has to decide whether that name is a type, which is erased from the output, or a value, which is kept. It cannot look into the other file to find out. `isolatedModules` requires you to say which, by writing `export type` for a type:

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

The commands before `tsc` print nothing. The position `(2,10)` points at `Account` in `export { Account }`. `Account` is an `interface`, a pure type with nothing at runtime, so a single-file transpiler that looks only at `reexport.ts` cannot tell that `export { Account }` should be erased rather than emitted as a real export. `TS1205` makes you spell it out. The fix is to mark both the import and the export as type-only:

```console runnable
$ cat > reexport.ts <<'EOF'
import type { Account } from "./types"
export type { Account }
EOF

$ tsc

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`. Now the intent is written in the file itself. `Account` is a type, both lines are erased, and any transpiler produces the same output that `tsc` would.

```quiz
id: emit-isolated-reexport
question: "Why does `isolatedModules` reject `export { Account }` when `Account` is an imported interface?"
options:
  - text: "A single-file transpiler cannot see the other file, because only there does it learn that `Account` is a type, so you write `export type`"
    correct: true
  - "Interfaces cannot be exported, because exporting one is always illegal in TypeScript"
  - "Re-exports are banned, because `isolatedModules` forbids them entirely"
  - "Only classes re-export, because an interface must become a class first"
explain: "`isolatedModules` guarantees that each file transpiles on its own. Whether a re-exported name is a type cannot be known without the other file, so the flag requires `export type` to state it in this file."
```

## verbatimModuleSyntax and type-only imports

`verbatimModuleSyntax` is the stronger and more modern sibling. It makes the compiler emit imports and exports exactly as written, with no quiet removal. So a type that you import only for use in type positions must be marked `type`, and the transpiler knows to drop it rather than emit a runtime `import`:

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

The position `(1,10)` points at `Account` in the import. The import mixes a type, `Account`, and a value, `makeId`, in one statement. Under `verbatimModuleSyntax`, the compiler will not strip the type for you. You mark it with an inline `type` modifier, so that the one import keeps the value and drops the type:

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

`tsc` prints nothing, and `echo` prints `exit 0`. The inline `type` keyword on `Account` tells every tool that this name is a type to erase, while `makeId` stays a real runtime import. This is the recommended modern setting, because it removes all the guesswork about which imports survive into the output. It also covers the re-export case, so the earlier `export { Account }` under `verbatimModuleSyntax` gets the same `TS1205`, with the flag name changed in the message.

## erasableSyntaxOnly bans syntax that emits code

The last flag goes further still. Most of TypeScript is *erasable*, which means that you can delete the type annotations and have valid JavaScript. But a few old features are not, namely `enum`, parameter properties and namespaces with runtime content. They emit real JavaScript of their own, and a single-file transpiler that only strips types cannot produce that code. `erasableSyntaxOnly` forbids those features, so that erasing types is all that any tool ever has to do:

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

Two features broke the rule. The first error, at `(1,6)`, points at the name `Color` in `enum Color`, which compiles to a real runtime object. The second, at `(8,15)`, points at `private` in `constructor(private color: Color)`. That parameter property also generates `this.color = color`. Neither can be erased. The fix is to write them as plain JavaScript that the compiler only needs to strip types from. Use a `const` object with a matching union type instead of the enum, and an explicit field with an ordinary assignment in the constructor instead of the parameter property.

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

`tsc` prints nothing, and `echo` prints `exit 0`. Now every construct in the file is a type annotation or plain JavaScript, so stripping the types is enough. One behavior changed. `describe()` now returns the number `1`, because a `const` object has no reverse mapping from values to names the way `Color[this.color]` had with the enum. [[enums-and-const]] recommends the same style on its own merits, and `erasableSyntaxOnly` turns that preference into a rule that the compiler enforces.

```quiz
id: emit-erasable
question: "What does `erasableSyntaxOnly` forbid, and why?"
options:
  - text: "Features such as `enum` and parameter properties, because they emit real runtime code that a type stripper cannot produce"
    correct: true
  - "All class syntax, because classes cannot be erased"
  - "Type annotations, because it replaces them with runtime checks"
  - "Imports and exports, because they must all be type-only"
explain: "Most TypeScript is erasable, so removing the types leaves JavaScript. `enum`, parameter properties and runtime namespaces are not, because they generate code. The flag bans them, so that a single-file transpiler only ever needs to erase types."
```

```mistakes
- **Thinking that these flags change what `tsc` emits for correct code.** They do not. They reject constructs that a single-file transpiler could not handle, so your code stays portable across build tools, and well-formed modern code compiles unchanged.
- **Reaching for `enum` under `erasableSyntaxOnly`.** It cannot be erased, and the flag rejects it. Use a `const` object with a union type, which is more flexible anyway.
- **Mixing a type and a value in one import under `verbatimModuleSyntax` without marking the type.** Add the inline `type` modifier to the type name, and the value stays a real import.
- **Assuming that `isolatedModules` and `verbatimModuleSyntax` are the same.** They overlap, but `verbatimModuleSyntax` is stricter and also requires type-only imports. Modern projects prefer it.
```

## Practice

```task
id: emit-type-only-import
title: Make an import type-only
goal: |
  Work in `~/lab/tsconfig-in-depth/emit-task`. Under `verbatimModuleSyntax`,
  an `app.ts` fails with `TS1484`, because it imports the type `User` as if
  it were a value. Fix the import, so that the type is marked type-only while
  the value `greet` stays a runtime import.

  One check runs `tsc && echo clean`, which must print exactly:

  ```
  clean
  ```

  Another looks for `type User` in `app.ts`.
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
  - '`TS1484` means that a type was imported as a value.'
  - 'Mark only the type with an inline modifier, as in `import { type User, greet } from "./lib"`.'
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
  Work in `~/lab/tsconfig-in-depth/emit-task`. Under `erasableSyntaxOnly`, a
  `status.ts` fails with `TS1294`, because it uses an `enum`. Rewrite the
  `enum` as a `const` object with `as const` and a matching union type, and
  keep the same member names, so that the file compiles.

  One check runs `tsc -p erase.json && echo clean`, which must print
  exactly:

  ```
  clean
  ```

  Another makes sure that `enum Status` no longer appears in `status.ts`.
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
  - 'Add `type Status = (typeof Status)[keyof typeof Status]`, so that the type name still works.'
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
