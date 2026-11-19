---
id: interfaces-and-boundaries
title: "Interfaces and boundaries"
summary: "The exports of a module are its public contract. Someone can depend on everything that you export, so the smaller and more deliberate that surface, the freer you are to change the inside. This lesson draws the boundary three ways, each shown against a real `tsc`. It marks type-only imports with `import type`, so that the value and type channels stay separate, as `verbatimModuleSyntax` enforces. It returns a narrower type than it holds, so that internal fields never leak to callers. And it depends on an interface rather than a concrete module, so that either side can change on its own."
minutes: 24
objectives:
  - "Treat the export list of a module as its public contract, and keep it small on purpose"
  - "Separate the type channel from the value channel with `import type` and `export type`"
  - "Let `verbatimModuleSyntax` enforce type-only imports, and see Node crash on a plain type import"
  - "Hide internal fields by returning a narrower type than the value has"
  - "Depend on an interface at a boundary, so that the implementation and the consumer can change on their own"
sources:
  - title: "TypeScript Handbook: Modules (type-only imports and exports)"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#type-only-imports-and-exports
  - title: "TSConfig reference: verbatimModuleSyntax"
    url: https://www.typescriptlang.org/tsconfig/#verbatimModuleSyntax
  - title: "TypeScript Handbook: Object Types (interfaces)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "The full module reference, covering `export`, `import`, default and named exports and re-exports, the mechanics behind the boundary that this lesson draws."
  - title: "TSConfig reference: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
    kind: reference
    note: "The related flag that guarantees that each file can be transpiled alone, which is the constraint that makes type-only imports necessary in the first place."
---

## The export list is the contract

Every name that a module exports is a promise. Once another file imports it, you can no longer rename it, change its shape or remove it without breaking that caller. The export is part of your public contract whether you meant it to be or not. The inside of a module is yours to rearrange freely, and the boundary is where the code of other people touches yours. Good module design keeps that boundary small and deliberate. Export the two functions and the one type that callers need, and keep the five helpers that support them unexported, where you can change them at will.

This lesson draws that boundary with three concrete tools. The first is about which channel an import travels on.

## Two channels, values and types

A module exports two different kinds of thing that look the same where they are imported. *Values*, such as functions, classes and constants, exist at runtime. *Types*, such as type aliases and interfaces, vanish when the code is compiled. This module exports one of each.

```console runnable
$ mkdir -p ~/lab/design/bound

$ cd ~/lab/design/bound

$ cat > user.ts <<'EOF'
export type User = { id: string; name: string }

export function makeUser(id: string, name: string): User {
  return { id, name }
}
EOF
```

These commands print nothing. `User` is a type, and `makeUser` is a value. Now import both the obvious way, with a plain `import`, and type-check with `verbatimModuleSyntax` turned on.

```console runnable
$ cat > app.ts <<'EOF'
import { User, makeUser } from "./user.ts"

const u: User = makeUser("1", "ada")
console.log(u.name)
EOF
```

```console
$ tsc --noEmit --verbatimModuleSyntax --allowImportingTsExtensions app.ts
app.ts(1,10): error TS1484: 'User' is a type and must be imported using a type-only import when 'verbatimModuleSyntax' is enabled.
```

Line 1, column 10 is `User` in the import, and TS1484 is the compiler insisting that you say which channel `User` came in on. With `verbatimModuleSyntax` turned on, TypeScript emits your import and export statements verbatim. It does not work out which names are types and quietly drop them. That matches what a tool that compiles one file at a time does, because it cannot see into `user.ts` to learn that `User` is only a type.

Node itself is such a tool. It runs a `.ts` file by stripping the types out of that one file, and it leaves the import statement as you wrote it. Run `app.ts` with Node, and it crashes.

```console
$ node app.ts
(node:2717) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/design/bound/app.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
file:///home/learner/lab/design/bound/app.ts:1
import { User, makeUser } from "./user.ts"
         ^^^^
SyntaxError: The requested module './user.ts' does not provide an export named 'User'
    at #asyncInstantiate (node:internal/modules/esm/module_job:455:21)
    at process.processTicksAndRejections (node:internal/process/task_queues:104:5)
    at async ModuleJob.run (node:internal/modules/esm/module_job:553:5)
    at async node:internal/modules/esm/loader:647:26
    at async asyncRunEntryPointWithESMLoader (node:internal/modules/run_main:101:5)

Node.js v24.22.2
$ echo $?
1
```

The first four lines are a warning, not the error. The number after `node:` is the process ID, which changes on every run. `~/lab/package.json` has no `"type"` field, so Node first tried to read `app.ts` as CommonJS, found `import` syntax and read it again as an ES module. The warning tells you how to skip that extra work.

The error comes next. Node prints the file and line, the import line itself and carets under `User`. Stripping the types from `user.ts` removed `export type User` completely, so at runtime `user.ts` exports only `makeUser`. The import asks for a `User` that does not exist, and Node throws a `SyntaxError` before any of the code runs. The `at` lines are the stack inside the module loader of Node, and the last line names the Node version, which moves as the lab updates. The exit status is `1`.

`tsx app.ts` happens to print `ada`, because esbuild, which `tsx` uses, drops an import that is never used as a value. Whether the code runs should not depend on which tool runs it. So mark the type import with `import type`.

```console runnable
$ cat > app2.ts <<'EOF'
import { makeUser } from "./user.ts"
import type { User } from "./user.ts"

const u: User = makeUser("1", "ada")
console.log(u.name)
EOF
```

```console
$ tsc --noEmit --verbatimModuleSyntax --allowImportingTsExtensions app2.ts
```

`tsc` prints nothing and exits with `0`, so the file type-checks cleanly. At runtime, the split pays off. `import type { User }` is erased entirely, which leaves only the value import of `makeUser`, so the running program carries no trace of the type.

```console
$ tsx app2.ts
ada
```

`node app2.ts` prints the same `ada`, after the same warning about the missing `"type"` field. The boundary is now honest about what crosses it at runtime and what crosses it only at compile time. `export type User` on the other side does the same job in the other direction. It marks an export as type-only, so that a consumer and a bundler both know that it disappears from the output. [[modules]] covers the import and export forms in full. The `allowImportingTsExtensions` flag here only lets the examples write `./user.ts` with its real extension.

```quiz
id: iab-import-type
question: "Why does `verbatimModuleSyntax` require you to write `import type { User }` instead of a plain `import { User }`?"
options:
  - text: "Imports are emitted verbatim, with no type-only names dropped, because a tool that compiles one file at a time cannot see that `User` is a type, so you have to mark it"
    correct: true
  - "`import type` loads the module faster at runtime, because it skips the cache"
  - "Plain imports are forbidden for every name under that flag, because all imports must say their channel"
  - "`User` turns into a runtime value, because `import type` creates one"
explain: "Under `verbatimModuleSyntax`, the compiler does not work out and drop type-only imports, so your import and export statements stay as written. A tool that compiles the file alone cannot know that `User` is type-only, so you declare it with `import type`, and that import is then erased from the output."
```

## Hiding internals by narrowing the return

The second tool is about which fields cross the boundary. A function can hold a rich internal value but hand callers a narrower type on purpose, and the compiler then forbids anyone outside from seeing the fields that you left out.

```console runnable
$ cat > boundary.ts <<'EOF'
type Account = { id: string; balance: number }

function publicView(a: Account): { id: string } {
  return a
}

const shown = publicView({ id: "a1", balance: 999 })
console.log(shown.balance)
EOF
```

```console
$ tsc --noEmit boundary.ts
boundary.ts(8,19): error TS2339: Property 'balance' does not exist on type '{ id: string; }'.
```

`publicView` takes a full `Account`, with `id` and `balance`, and returns it, but its return type is only `{ id: string }`. Returning the whole object is fine, because an `Account` has everything that a `{ id: string }` needs. What the caller receives, though, is typed `{ id: string }`, so `shown.balance` on line 8 is TS2339.

The field is still there at runtime, and `tsx boundary.ts` prints `999`. The type at the boundary has hidden it, so code that is type-checked cannot reach it. This is information hiding done with types. The return type is the contract, and it can expose less than the implementation holds. It is the same instinct as the narrow port from the lesson on dependency injection, which is to say exactly what crosses and no more. A type is not a security wall, though. A field that must never reach a caller, such as a password hash, belongs in a new object that leaves it out, such as `{ id: a.id }`.

## Depend on the interface, not the module

The third tool is about what a boundary is expressed in. When one part of a program uses another, have it depend on an *interface* that describes what it needs, not on the concrete module that happens to provide it today.

```ts
export interface Store {
  get(key: string): string | undefined
  set(key: string, value: string): void
}
```

Code that needs storage takes a `Store`. A `MemoryStore` and a `RedisStore` both implement `Store` by their shape, because TypeScript is structural, so neither even has to write `implements Store`. Either one can be passed wherever a `Store` is expected. The consumer imports the `Store` type, and it does not import `RedisStore`.

That is the boundary. The interface is the fixed contract in the middle, and the implementation on one side and the user on the other can each change without disturbing the other, as long as the interface holds. [[type-aliases-vs-interfaces]] compares `interface` and `type` for naming these contracts. [[the-project-layout]] covers where the boundary files sit, so that an `index.ts` can present the whole public surface of a module in one place. A boundary that crosses a package line is described by a declaration file, the subject of [[declaration-files]].

```mistakes
- **Exporting everything just in case.** A wide export list is a wide contract. Every exported helper is something that a caller can depend on and that you can no longer change freely. Export what the boundary needs, and leave the rest unexported.
- **Importing a type with a plain import.** Under `verbatimModuleSyntax`, that is error TS1484. Without the flag, the compiler accepts it, even with `isolatedModules`, and the import then reaches any tool that strips types file by file, such as Node, which crashes with `does not provide an export named`. Use `import type` for types, and `export type` for exports that are only types.
- **Returning the full internal object from a public function.** If the return type is the rich internal shape, every field leaks across the boundary. Narrow the return type to what callers should see. The extra fields stay at runtime, but the type hides them.
- **Depending on a concrete class across a boundary.** Importing `RedisStore` where a `Store` interface would do couples the consumer to one implementation again. Depend on the interface, so that either side can change alone.
- **Putting the boundary type in the same file as one implementation.** Then every consumer drags in that implementation to get the type. Keep the shared interface in its own module, or in an `index.ts`, that neither implementation owns.
```

## Practice

```task
id: iab-split-imports
title: Split a value import from a type import
goal: |
  Work in `~/lab/design/task-bound`. Create `shapes.ts`, which exports `type Shape = { sides: number }` and `function triangle(): Shape { return { sides: 3 } }`. Then create `use.ts`, which imports `triangle` as a value and `Shape` as a type, with `import type`, declares `const s: Shape = triangle()` and logs `s.sides`.

  One check runs `tsc --noEmit --verbatimModuleSyntax --allowImportingTsExtensions use.ts`, finds no errors, and prints `clean`. One checks that `use.ts` imports `Shape` with `import type`, and prints `ok`. The last runs `tsx use.ts`, and must print exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/design/task-bound
hints:
  - 'Write two import lines, `import { triangle } from "./shapes.ts"` and `import type { Shape } from "./shapes.ts"`.'
  - 'A plain `import { Shape }` fails with TS1484 under `verbatimModuleSyntax`, and the `type` keyword is what fixes it.'
  - 'Import the file with its `.ts` extension, which the `allowImportingTsExtensions` flag permits.'
checks:
  - name: use.ts type-checks clean under verbatimModuleSyntax
    run: 'cd /home/learner/lab/design/task-bound && tsc --noEmit --verbatimModuleSyntax --allowImportingTsExtensions use.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The Shape import is marked type-only
    run: 'cd /home/learner/lab/design/task-bound && grep -qE "import type \{\s*Shape" use.ts && echo ok'
    expect: ok
  - name: Running it prints the side count
    run: 'cd /home/learner/lab/design/task-bound && tsx use.ts'
    expect: '3'
solution: |
  cd ~/lab/design/task-bound
  cat > shapes.ts <<'EOF'
  export type Shape = { sides: number }
  export function triangle(): Shape {
    return { sides: 3 }
  }
  EOF
  cat > use.ts <<'EOF'
  import { triangle } from "./shapes.ts"
  import type { Shape } from "./shapes.ts"

  const s: Shape = triangle()
  console.log(s.sides)
  EOF
  tsc --noEmit --verbatimModuleSyntax --allowImportingTsExtensions use.ts
  tsx use.ts
```

```task
id: iab-hide-field
title: Hide an internal field behind a narrow return type
goal: |
  Work in `~/lab/design/task-hide`. Write `profile.ts` with `type Profile = { name: string; passwordHash: string }` and a function, `publicProfile(p: Profile): { name: string }`, that returns the profile. Then try to read `.passwordHash` from the result of the function. The file is meant to fail type-checking.

  One check confirms that the return type of `publicProfile` is `{ name: string }`, and prints `ok`. The last runs `tsc --noEmit profile.ts`, looks for `error TS2339` in its output, which proves that the boundary hid the field, and prints `ok`.
setup: |
  mkdir -p /home/learner/lab/design/task-hide
hints:
  - 'The parameter is the full `Profile`, and the return type is only `{ name: string }`.'
  - 'Returning the whole `p` is allowed, because it has everything that `{ name: string }` needs. The caller only loses sight of the extra field.'
  - 'The file is meant to fail type-checking on the read of `passwordHash`, and that rejection is the point.'
checks:
  - name: The return type exposes only name
    run: 'cd /home/learner/lab/design/task-hide && grep -qE "publicProfile\s*\(.*\)\s*:\s*\{\s*name\s*:\s*string\s*\}" profile.ts && echo ok'
    expect: ok
  - name: Reading the hidden field is rejected
    run: 'cd /home/learner/lab/design/task-hide && tsc --noEmit profile.ts 2>&1 | grep -qF "error TS2339" && echo ok'
    expect: ok
solution: |
  cd ~/lab/design/task-hide
  cat > profile.ts <<'EOF'
  type Profile = { name: string; passwordHash: string }

  function publicProfile(p: Profile): { name: string } {
    return p
  }

  const shown = publicProfile({ name: "ada", passwordHash: "x" })
  console.log(shown.passwordHash)
  EOF
  tsc --noEmit profile.ts
```
