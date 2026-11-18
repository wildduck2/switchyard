---
id: mapped-types-over-unions
title: "Mapped types over unions"
summary: "The source a mapped type loops over does not have to be `keyof T`. It can be a union of string literals written out, as in `{ [K in \"a\" | \"b\"]: ... }`, which is how `Record` builds a type from a set of keys. And when a mapped type over `keyof T` gets a union as its `T`, it *distributes*: the map runs once for each union member, and the results are joined back into a union. This lesson maps over a literal key union, then watches a homomorphic mapped type distribute over a union of object types and reads the result back from the error the distribution produces."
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
    note: "Distribution turns a map over a union into a union of maps. This chapter explains union types and why a union exposes only its shared members, and [[narrowing]] covers how you recover a single member."
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: reference
    note: "Distribution happens only for a homomorphic mapped type, one written as `[K in keyof T]` over a bare type parameter `T`. The `keyof T` form is what makes the map split the union."
---

## Mapping over a literal key union

A mapped type iterates over the key union you give it. Usually that is `keyof T`, but it can be a union of string literals written out by hand. Each literal becomes a key in the result:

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

`Flags` has exactly three boolean members: `read`, `write` and `exec`. The built-in `Record<Keys, Value>` builds the same shape, so `Record<"read" | "write" | "exec", boolean>` is this mapped type. Whenever you build an object type from a known set of keys and one value type, you are mapping over a literal union.

```quiz
id: mt-union-record
question: "What is `{ [K in \"a\" | \"b\"]: number }` equivalent to?"
options:
  - text: "`Record<\"a\" | \"b\", number>`, an object with keys `a` and `b`, both `number`"
    correct: true
  - "`number[]`, an array of numbers"
  - "`{ a: \"a\"; b: \"b\" }`, with the keys as values"
  - "`\"a\" | \"b\"`, the union of keys"
explain: "Mapping over a literal key union produces one member for each literal, each with the given value type. That is what `Record<Keys, Value>` does."
```

## Distribution over a union of objects

A mapped type written as `[K in keyof T]` over a bare type parameter `T` is called *homomorphic*, because it follows the structure of `T`. When such a map gets a union as `T`, it *distributes*: the map runs separately on each union member, and the results are joined into a union. Apply a `Partialize` to a union of two object types:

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
declare const s: MaybeShape;
```

The last line declares `s` as `MaybeShape` and does not expand the alias. `MaybeShape` is not one flat object with `radius` and `side` both optional. The map distributed, so `MaybeShape` is `Partialize<Circle> | Partialize<Square>`, which is `{ radius?: number } | { side?: number }`. You can see the distribution by reading a member that exists on only one branch:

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

The second line of the error shows the distribution: `MaybeShape` includes `Partialize<Square>`, which has no `radius`. Because the result is a union, only members present on every branch are reachable without narrowing, the rule [[narrowing]] covers. The map ran once for each union member and kept the results apart.

```mistakes
- **Expecting a map over a union to merge the members.** A homomorphic map distributes, so `Partialize<A | B>` is `Partialize<A> | Partialize<B>`, a union, not one object with the keys of both. To reach a member that only one branch has, narrow first.
- **Thinking every mapped type distributes.** Only a homomorphic map, `[K in keyof T]` over a bare `T`, splits a union. A map written in place as `[K in keyof (A | B)]` uses only the keys the union members share.
- **Confusing a literal-union map with `keyof`.** `{ [K in "a" | "b"]: V }` maps over keys you wrote by hand, and `{ [K in keyof T]: V }` maps over a type's own keys. Both are mapped types with different key sources.
- **Forgetting that `Record` is this map.** A hand-written `{ [K in Keys]: V }` means the same as `Record<Keys, V>` but is harder to read. Use `Record` unless you are also transforming the value or the key.
```

## Practice

```task
id: mt-union-record-build
title: Build a Record from a key union
goal: |
  Work in `~/lab/mapped-types`. Write `perms.ts` with a mapped type `Perms<K extends string> = { [P in K]: boolean }` and apply it as `type FilePerms = Perms<"read" | "write">`. Then build a `value` with both keys, and print `value.read` and `value.write` on separate lines.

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
  Still in `~/lab/mapped-types`, write `distribute.ts` that reproduces the distribution. It needs a `type Dog = { bark: string }`, a `type Cat = { meow: string }`, a homomorphic `type Optionalize<T> = { [K in keyof T]?: T[K] }`, a `type Pet = Dog | Cat`, a `type MaybePet = Optionalize<Pet>`, a `declare const p: MaybePet` and a final line `const b = p.bark` that reads a member found on only one branch.

  Run `tsc --noEmit --strict distribute.ts` and confirm that the error shows the distributed union, with `bark` missing from `Optionalize<Cat>`:

  ```
  distribute.ts(7,13): error TS2339: Property 'bark' does not exist on type 'MaybePet'.
    Property 'bark' does not exist on type 'Optionalize<Cat>'.
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The homomorphic `[K in keyof T]` map distributes over the union `Dog | Cat`.'
  - '`bark` exists only on `Dog`, so it is missing from the `Cat` branch.'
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
