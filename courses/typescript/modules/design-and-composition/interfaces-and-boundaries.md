---
id: interfaces-and-boundaries
title: "Interfaces and boundaries"
summary: "A module's exports are its public contract: everything you export, someone can depend on, so the smaller and more deliberate that surface, the freer you are to change the inside. This lesson draws the boundary three ways — marking type-only imports with `import type` so the value and type channels stay separate (enforced by `verbatimModuleSyntax`), returning a narrower type than you hold so internal fields never leak to callers, and depending on an interface rather than a concrete module so either side can change independently — each shown against a real `tsc`."
minutes: 24
objectives:
  - "Treat a module's export list as its public contract and keep it intentionally small"
  - "Separate the type channel from the value channel with `import type` and `export type`"
  - "Let `verbatimModuleSyntax` enforce type-only imports, and know why that matters for erasure"
  - "Hide internal fields by returning a narrower type than the value actually has"
  - "Depend on an interface at a boundary so implementation and consumer can change independently"
sources:
  - title: "TypeScript Handbook: Modules — type-only imports and exports"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html#type-only-imports-and-exports
  - title: "TSConfig reference: verbatimModuleSyntax"
    url: https://www.typescriptlang.org/tsconfig/#verbatimModuleSyntax
  - title: "TypeScript Handbook: Object Types — interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
    kind: reference
    note: "The full module reference — `export`, `import`, default vs named, re-exports — the mechanics behind the boundary this lesson draws."
  - title: "TSConfig reference: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
    kind: reference
    note: "The related flag that guarantees each file can be transpiled alone, which is the constraint that makes type-only imports necessary in the first place."
---

## The export list is the contract

Every name a module `export`s is a promise. Once another file imports it, you can no longer rename it, change its shape, or remove it without breaking that caller — the export is part of your public contract whether you meant it to be or not. The inside of a module is yours to rearrange freely; the boundary is where other people's code touches yours, and the discipline of good module design is keeping that boundary small and deliberate. Export the two functions and one type that callers need; keep the five helpers that support them unexported, where you can change them at will.

This lesson draws that boundary with three concrete tools. The first is about *which channel* an import travels on.

## Two channels: values and types

A module exports two different kinds of thing that look the same at the import site: **values** (functions, classes, constants — things that exist at runtime) and **types** (type aliases, interfaces — things that vanish when the code is compiled). Here is a module that exports one of each:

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

`User` is a type; `makeUser` is a value. Now import both the obvious way, as a plain `import`, and type-check with `verbatimModuleSyntax` on:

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

**TS1484** is the compiler insisting you say which channel `User` came in on. With `verbatimModuleSyntax` enabled, TypeScript emits your import and export statements *verbatim* — it does not analyse which names are types and quietly drop them. That is what a single-file transpiler (esbuild, the SWC-based tools, the native `tsc`'s fast paths) needs, because it compiles each file alone and cannot see into `user.ts` to learn that `User` is type-only. So you have to tell it. Mark the type import with `import type`:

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

Clean — `tsc` prints nothing. And at runtime the split pays off: `import type { User }` is erased entirely, leaving only the value import of `makeUser`, so the running program carries no trace of the type:

```console
$ tsx app2.ts
ada
```

The payoff is that the boundary is now honest about what crosses it at runtime versus compile time. `export type User` on the other side does the same job in the other direction — it marks an export as type-only, so a consumer and a bundler both know it disappears from the output. `[[modules]]` covers the import and export forms in full; the `allowImportingTsExtensions` flag here just lets the examples write `./user.ts` with its real extension.

```quiz
id: iab-import-type
question: "Why does `verbatimModuleSyntax` require you to write `import type { User }` instead of a plain `import { User }`?"
options:
  - text: "It emits imports verbatim without eliding type-only names, so a single-file transpiler — which cannot see that `User` is a type — needs you to mark it explicitly"
    correct: true
  - "`import type` loads the module faster at runtime"
  - "Plain imports are forbidden for all names under that flag"
  - "It changes `User` into a runtime value"
explain: "Under `verbatimModuleSyntax` the compiler does not analyse and drop type-only imports; it keeps your import/export statements as written. A transpiler compiling the file in isolation can't know `User` is type-only, so you declare it with `import type`, and that import is then erased from the output."
```

## Hiding internals by narrowing the return

The second tool is about *which fields* cross the boundary. A function can hold a rich internal value but hand callers a deliberately narrower type — and the compiler then forbids anyone outside from seeing the fields you left out:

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

`publicView` takes a full `Account` — `id` and `balance` — and returns it, but its *return type* is only `{ id: string }`. Returning the whole object is fine (an `Account` has everything a `{ id: string }` needs). What the caller receives, though, is typed `{ id: string }`, so `shown.balance` is **TS2339** — the field is still there at runtime, but the boundary's type has hidden it, and type-checked code cannot reach it. This is information hiding done with types: the return type is the contract, and it can expose less than the implementation holds. It is the same instinct as the narrow *port* in `[[dependency-injection]]` — say exactly what crosses, no more.

## Depend on the interface, not the module

The third tool is about *what a boundary is expressed in terms of*. When one part of a program uses another, have it depend on an **interface** describing what it needs, not on the concrete module that happens to provide it today:

```console
$ cat store.ts
export interface Store {
  get(key: string): string | undefined
  set(key: string, value: string): void
}
```

Code that needs storage takes a `Store`. A `MemoryStore` and a `RedisStore` both *implement* `Store` — by shape, since TypeScript is structural, so neither even has to write `implements Store` — and either can be passed wherever a `Store` is expected. The consumer imports the `Store` type; it does not import `RedisStore`. That is the boundary: the interface is the fixed contract in the middle, and the implementation on one side and the user on the other can each change without disturbing the other, as long as the interface holds. `[[type-aliases-vs-interfaces]]` compares `interface` and `type` for naming these contracts, and `[[the-project-layout]]` covers where the boundary files sit so an `index.ts` can present a module's whole public surface in one place. A boundary that crosses a package line is described by a declaration file — the subject of `[[declaration-files]]`.

## Mistakes

```mistakes
- **Exporting everything "just in case."** A wide export list is a wide contract. Every exported helper is something a caller can depend on and you can no longer freely change. Export what the boundary needs; leave the rest unexported.
- **Plain-importing a type under a strict module setting.** With `verbatimModuleSyntax` or `isolatedModules`, a type imported as a value is an error (or worse, a stray runtime import). Use `import type` for types, and `export type` for type-only exports.
- **Returning the full internal object from a public function.** If the return type is the rich internal shape, every field leaks across the boundary. Narrow the return type to what callers should see; the extra fields stay at runtime but the type hides them.
- **Depending on a concrete class across a boundary.** Importing `RedisStore` where a `Store` interface would do re-couples the consumer to one implementation. Depend on the interface so either side can change alone.
- **Putting the boundary type in the same file as one implementation.** Then every consumer drags in that implementation to get the type. Keep the shared interface in its own module (or an `index.ts`) that neither implementation owns.
```

## Practice

```task
id: iab-split-imports
title: Split a value import from a type import
goal: |
  Work in `~/lab/design/task-bound`. Create `shapes.ts` that exports `type Shape = { sides: number }` and `function triangle(): Shape { return { sides: 3 } }`. Then create `use.ts` that imports `triangle` as a value and `Shape` as a type (`import type`), declares `const s: Shape = triangle()`, and logs `s.sides`.

  Under `tsc --noEmit --verbatimModuleSyntax --allowImportingTsExtensions use.ts`, `use.ts` must type-check cleanly, and `tsx use.ts` must print `3`.
setup: |
  mkdir -p /home/learner/lab/design/task-bound
hints:
  - 'Two import lines: `import { triangle } from "./shapes.ts"` and `import type { Shape } from "./shapes.ts"`.'
  - 'A plain `import { Shape }` would fail with TS1484 under `verbatimModuleSyntax` — the `type` keyword is what fixes it.'
  - 'Import the `.ts` extension exactly; the `allowImportingTsExtensions` flag permits it.'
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
  Work in `~/lab/design/task-hide`. Write `profile.ts` with `type Profile = { name: string; passwordHash: string }` and a function `publicProfile(p: Profile): { name: string }` that returns the profile. Then, on the next line, try to read `.passwordHash` from the function's result.

  Running `tsc --noEmit profile.ts` must reject that read with a property-does-not-exist error (TS2339), proving the boundary hid the field.
setup: |
  mkdir -p /home/learner/lab/design/task-hide
hints:
  - 'The parameter is the full `Profile`; the return TYPE is only `{ name: string }`.'
  - 'Returning the whole `p` is allowed — it has everything `{ name: string }` needs. The caller just cannot see the extra field.'
  - 'This file is meant to fail type-checking on the `passwordHash` access — that rejection is the point.'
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
