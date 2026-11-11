---
id: mapped-types-over-unions
title: "Mapped types over unions"
summary: "The source a mapped type loops over does not have to be `keyof T`. It can be a union of string literals written directly — `{ [K in \"a\" | \"b\"]: ... }` — which is how `Record` builds a type from a set of keys. And when a mapped type written over `keyof T` is applied to a type parameter that turns out to be a union, it *distributes*: the map runs once per union member and the results are unioned back together. This lesson maps over a literal key union, then watches a homomorphic mapped type distribute over a union of object types, read back from the error the distribution produces."
minutes: 23
objectives:
  - "Map over a literal union of keys, not only `keyof T`"
  - "Recognize this as the shape of the `Record` utility type"
  - "See a mapped type over `keyof T` distribute across a union"
  - "Read a distributed result from a member-access error"
  - "Explain why only shared members are reachable on the distributed union"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Distributive Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#distributive-conditional-types
  - title: "TypeScript Handbook: Record"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#recordkeys-type
resources:
  - title: "TypeScript Handbook: Union Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
    kind: docs
    note: "Distribution turns a map over a union into a union of maps. If union types or why a union exposes only shared members is unfamiliar, this is the chapter, with [[narrowing]] for how you recover a single member."
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: reference
    note: "Distribution only happens for a *homomorphic* mapped type — one written as `[K in keyof T]` over a naked `T`. The `keyof T` form is what makes the map follow the union apart."
---

## Mapping over a literal key union

A mapped type iterates whatever key union you give it. Usually that is `keyof T`, but it can be a union of string literals written out directly. Each literal becomes a key in the result:

```console runnable
$ mkdir -p ~/lab/mapped-types

$ cd ~/lab/mapped-types

$ cat > flags.ts <<'EOF'
type Flags = { [K in "read" | "write" | "exec"]: boolean }
declare const f: Flags
EOF

$ tsc --declaration --emitDeclarationOnly flags.ts

$ cat flags.d.ts
type Flags = {
    [K in "read" | "write" | "exec"]: boolean;
};
declare const f: Flags;
```

`Flags` has exactly three boolean members: `read`, `write`, and `exec`. This is the exact shape of the built-in `Record<Keys, Value>` — `Record<"read" | "write" | "exec", boolean>` is this same mapped type. Whenever you build an object type from a known set of keys and one value type, you are mapping over a literal union.

```quiz
id: mt-union-record
question: "What is `{ [K in \"a\" | \"b\"]: number }` equivalent to?"
options:
  - text: "`Record<\"a\" | \"b\", number>` — an object with keys `a` and `b`, both `number`"
    correct: true
  - "`number[]` — an array of numbers"
  - "`{ a: \"a\"; b: \"b\" }` — the keys as values"
  - "`\"a\" | \"b\"` — just the union of keys"
explain: "Mapping over a literal key union produces one member per literal, each with the given value type. That is precisely what `Record<Keys, Value>` does."
```

## Distribution over a union of objects

A mapped type written as `[K in keyof T]` over a naked type parameter `T` is called **homomorphic** — it follows the structure of `T`. When such a map is applied to a type that is itself a union, it *distributes*: the map runs separately on each union member, and the results are unioned. Apply a `Partialize` to a union of two object types:

```console runnable
$ cat > shapes.ts <<'EOF'
type Circle = { radius: number }
type Square = { side: number }
type Partialize<T> = { [K in keyof T]?: T[K] }
type Shape = Circle | Square
type MaybeShape = Partialize<Shape>
declare const s: MaybeShape
EOF

$ tsc --declaration --emitDeclarationOnly shapes.ts

$ cat shapes.d.ts
type Circle = {
    radius: number;
};
type Square = {
    side: number;
};
type Partialize<T> = {
    [K in keyof T]?: T[K];
};
type Shape = Circle | Square;
type MaybeShape = Partialize<Shape>;
```

`MaybeShape` is not one flat object with `radius` and `side` both optional. The map distributed: it is `Partialize<Circle> | Partialize<Square>`, i.e. `{ radius?: number } | { side?: number }`. See the distribution by reaching for a member that lives on only one branch:

```console runnable
$ cat > shapes.ts <<'EOF'
type Circle = { radius: number }
type Square = { side: number }
type Partialize<T> = { [K in keyof T]?: T[K] }
type Shape = Circle | Square
type MaybeShape = Partialize<Shape>
declare const s: MaybeShape
const r = s.radius
EOF

$ tsc --noEmit --strict shapes.ts
shapes.ts(7,13): error TS2339: Property 'radius' does not exist on type 'MaybeShape'.
  Property 'radius' does not exist on type 'Partialize<Square>'.
```

The second line of the error gives it away: `MaybeShape` includes `Partialize<Square>`, which has no `radius`. Because the result is a union, only members present on *every* branch are reachable without narrowing — exactly the rule from [[narrowing]]. The map ran once per union member and kept them apart.

```mistakes
- **Expecting a map over a union to merge the members.** A homomorphic map distributes; `Partialize<A | B>` is `Partialize<A> | Partialize<B>`, a union, not one object with everyone's keys. To reach a branch-specific member you must narrow first.
- **Thinking every mapped type distributes.** Only a homomorphic map — `[K in keyof T]` over a naked `T` — follows a union apart. A map over an explicit `[K in keyof (A | B)]` computed in place uses the union's shared keys instead.
- **Confusing a literal-union map with `keyof`.** `{ [K in \"a\" | \"b\"]: V }` maps over keys you wrote by hand; `{ [K in keyof T]: V }` maps over a type's own keys. Both are mapped types; the source differs.
- **Forgetting `Record` is just this.** Reaching for a hand-written `{ [K in Keys]: V }` when `Record<Keys, V>` says the same thing more clearly. Use `Record` unless you are also transforming the value or key.
```

## Practice

```task
id: mt-union-record-build
title: Build a Record from a key union
goal: |
  Work in `~/lab/mapped-types`. Write `perms.ts` with a mapped type `Perms<K extends string> = { [P in K]: boolean }`, apply it as `type FilePerms = Perms<"read" | "write">`, and build a value with both keys. Print `value.read` and `value.write`, one per line.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  true
  false
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The map is over the type parameter `K`, a union of string literals.'
  - '`Perms<"read" | "write">` has both keys, each `boolean`.'
  - 'Build `{ read: true, write: false }` and print each.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict perms.ts && echo clean
    expect: clean
  - name: It maps over a key union
    run: cd /home/learner/lab/mapped-types && grep -Eq 'in K' perms.ts && echo ok
    expect: ok
  - name: Running it prints both permission values
    run: cd /home/learner/lab/mapped-types && node perms.ts
    expect: |
      true
      false
solution: |
  cd ~/lab/mapped-types
  cat > perms.ts <<'EOF'
  type Perms<K extends string> = { [P in K]: boolean }
  type FilePerms = Perms<"read" | "write">
  const value: FilePerms = { read: true, write: false }
  console.log(value.read)
  console.log(value.write)
  EOF
  tsc --noEmit --strict perms.ts
  node perms.ts
```

```task
id: mt-union-distribute
title: Watch a map distribute over a union
goal: |
  Still in `~/lab/mapped-types`, write `distribute.ts` that reproduces the distribution: a `type Dog = { bark: string }`, a `type Cat = { meow: string }`, a homomorphic `type Optionalize<T> = { [K in keyof T]?: T[K] }`, a `type Pet = Dog | Cat`, a `type MaybePet = Optionalize<Pet>`, a `declare const p: MaybePet`, and a final line `const b = p.bark` that reaches for a member on only one branch.

  Run `tsc --noEmit --strict distribute.ts` and confirm the error shows the distributed union — that `bark` does not exist on `Optionalize<Cat>`:

  ```
  distribute.ts(7,13): error TS2339: Property 'bark' does not exist on type 'MaybePet'.
    Property 'bark' does not exist on type 'Optionalize<Cat>'.
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The homomorphic `[K in keyof T]` map distributes over the union `Dog | Cat`.'
  - '`bark` lives only on `Dog`, so it is missing from the `Cat` branch.'
  - 'The error names the branch that lacks the member.'
checks:
  - name: The error shows bark missing from the Cat branch
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict distribute.ts 2>&1 | grep -q "does not exist on type 'Optionalize<Cat>'" && echo ok
    expect: ok
solution: |
  cd ~/lab/mapped-types
  cat > distribute.ts <<'EOF'
  type Dog = { bark: string }
  type Cat = { meow: string }
  type Optionalize<T> = { [K in keyof T]?: T[K] }
  type Pet = Dog | Cat
  type MaybePet = Optionalize<Pet>
  declare const p: MaybePet
  const b = p.bark
  EOF
  tsc --noEmit --strict distribute.ts
```
