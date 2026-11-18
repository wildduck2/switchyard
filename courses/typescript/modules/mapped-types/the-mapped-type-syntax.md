---
id: the-mapped-type-syntax
title: "The mapped-type syntax"
summary: "A mapped type builds a new object type by walking the keys of an existing one, with the syntax `{ [K in keyof T]: ... }`. Read it as \"for each key `K` in `T`, give the result a member named `K`.\" It is a loop at the type level, and `Partial`, `Readonly`, `Pick` and several other utility types are built from it. This lesson writes an identity mapped type that copies a type unchanged and one that rewrites every value to `string`. It reads the shape back from the declaration file and the resolved members from a deliberate error."
minutes: 24
objectives:
  - "Write a mapped type with `{ [K in keyof T]: T[K] }`"
  - "Read `[K in keyof T]` as a loop that produces one member per key"
  - "Change every value type at once, as in `{ [K in keyof T]: string }`"
  - "Read a mapped type back from a declaration file and from an error"
  - "Know that a mapped type needs a key source to iterate"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "A mapped type is almost always written over a type parameter `T`, the type being mapped. [[generics]] covers type parameters."
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
    kind: docs
    note: "The built-in `Partial`, `Required`, `Readonly`, `Record` and `Pick` are all mapped types. This lesson teaches the syntax they are made of, and the rebuilding-the-utility-types lesson at the end of this module rebuilds three of them by hand."
---

## A loop over a type's keys

You already know `keyof T`, the union of a type's keys, and `T[K]`, the type of the member at key `K`. A *mapped type* puts them together into a loop: it walks every key of a source type and builds a new member for each one. The syntax looks like an index signature with `in` instead of a colon:

```text
{ [K in keyof T]: T[K] }
```

Read it left to right: for each key `K` in `keyof T`, give the new type a member named `K` whose type is `T[K]`. With the value `T[K]`, it copies each member unchanged. This is an *identity* mapped type, which produces a type structurally equal to `T`. Emit a declaration file and look at it:

```console runnable
$ mkdir -p ~/lab/mapped-types

$ cd ~/lab/mapped-types

$ cat > copy.ts <<'EOF'
type Identity<T> = { [K in keyof T]: T[K] }
type User = { id: number; name: string }
type Copy = Identity<User>
declare const c: Copy
EOF

$ tsc --declaration --emitDeclarationOnly copy.ts

$ cat copy.d.ts
type Identity<T> = {
    [K in keyof T]: T[K];
};
type User = {
    id: number;
    name: string;
};
type Copy = Identity<User>;
declare const c: Copy;
```

The compiler keeps the mapped type written out as `[K in keyof T]: T[K]` instead of expanding it, because that is how it displays a mapped type. `Copy` stays `Identity<User>`, a type with exactly the members `User` has. A mapped type is a loop at the type level, with one pass over the keys and one member produced for each key.

```quiz
id: mt-read-syntax
question: "How do you read `{ [K in keyof T]: T[K] }`?"
options:
  - text: "For each key `K` in `T`, produce a member named `K` whose type is `T[K]`"
    correct: true
  - "Pick a single key `K` out of `T`"
  - "Produce an array of `T`'s keys"
  - "Rename every key of `T` to the literal `K`"
explain: "A mapped type iterates `keyof T`, binding each key to `K` in turn and producing one member per key. With the value `T[K]`, it copies the member unchanged. Change the value part, and you transform every member at once."
```

## Changing every value at once

The identity map is only a starting point. A mapped type becomes useful when you change the value part. Write `string` instead of `T[K]`, and every member of the result becomes a `string`, whatever it was in the source:

```console runnable
$ cat > labels.ts <<'EOF'
type Stringify<T> = { [K in keyof T]: string }
type User = { id: number; admin: boolean }
type Labels = Stringify<User>
EOF

$ tsc --declaration --emitDeclarationOnly labels.ts

$ cat labels.d.ts
type Stringify<T> = {
    [K in keyof T]: string;
};
type User = {
    id: number;
    admin: boolean;
};
type Labels = Stringify<User>;
```

`Stringify<User>` keeps the keys `id` and `admin` but makes both values `string`. One line of type code rewrote every member. Unlike a result written out by hand, the mapped type keeps working when `User` gains new keys.

## Reading the resolved members from an error

The declaration file shows the mapped type's definition, not the members it resolves to for a given `T`. To see those, do what you did with `keyof`: assign a value the type cannot accept and let the errors show what each member requires. First, check that `Stringify<User>` demands two strings:

```console runnable
$ cat > check.ts <<'EOF'
type Stringify<T> = { [K in keyof T]: string }
type User = { id: number; admin: boolean }
const bad: Stringify<User> = { id: 1, admin: true }
EOF

$ tsc --noEmit check.ts
check.ts(3,32): error TS2322: Type 'number' is not assignable to type 'string'.
check.ts(3,39): error TS2322: Type 'boolean' is not assignable to type 'string'.
```

Both values are rejected: `id` must now be a `string`, not a `number`, and `admin` must be a `string`, not a `boolean`. The mapped type transformed each member. The identity map keeps every member of `User`, so each key that is required in `User` is required in the result. Leave one out and the compiler names it:

```console runnable
$ cat > copy.ts <<'EOF'
type Identity<T> = { [K in keyof T]: T[K] }
type User = { id: number; name: string }
const u: Identity<User> = { id: 1 }
EOF

$ tsc --noEmit copy.ts
copy.ts(3,7): error TS2741: Property 'name' is missing in type '{ id: number; }' but required in type 'Identity<User>'.
```

The compiler requires `name` because the loop produced it from `keyof User`. The next lesson covers the modifiers `readonly` and `?`, which decide whether each produced member is mutable or optional.

```mistakes
- **Forgetting the key source.** `{ [K]: T[K] }` is not a mapped type. Without `in`, the compiler reads `[K]` as a computed property name and reports `TS2304`, because no `K` is declared. A mapped type must say what to iterate, as in `[K in keyof T]` or `[K in SomeUnion]`.
- **Expecting the declaration file to expand the members.** The compiler prints a mapped type as `[K in keyof T]: ...`, not as its resolved keys. To see the members for a concrete `T`, trigger an error or hover in an editor.
- **Thinking a mapped type mutates `T`.** It builds a new type and leaves `T` untouched. `Stringify<User>` is a separate type, and `User` keeps its original value types.
- **Writing a mapped type where a plain object type would do.** If you are not transforming or iterating keys, write the object type directly. A mapped type is worth it only when it derives members from another type.
```

## Practice

```task
id: mt-syntax-all-string
title: Map every value to a string
goal: |
  Work in `~/lab/mapped-types`. Write `allstring.ts` with a mapped type `AllString<T> = { [K in keyof T]: string }` and apply it to `type Fields = { id: number; active: boolean }` as `type Row = AllString<Fields>`. Then build a `const row: Row` with string values for both keys, and print `row.id` and `row.active` on separate lines.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  7
  yes
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The value part of the map is `string`, so every member becomes a string.'
  - 'Give `row` string values, such as `{ id: "7", active: "yes" }`.'
  - 'Print with `console.log(row.id)` and then `console.log(row.active)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict allstring.ts && echo clean
    expect: clean
  - name: It uses a mapped type over keyof
    run: cd /home/learner/lab/mapped-types && grep -Eq 'in keyof' allstring.ts && echo ok
    expect: ok
  - name: Running it prints the two string values
    run: cd /home/learner/lab/mapped-types && node allstring.ts
    expect: |
      7
      yes
solution: |
  cd ~/lab/mapped-types
  cat > allstring.ts <<'EOF'
  type AllString<T> = { [K in keyof T]: string }
  type Fields = { id: number; active: boolean }
  type Row = AllString<Fields>
  const row: Row = { id: "7", active: "yes" }
  console.log(row.id)
  console.log(row.active)
  EOF
  tsc --noEmit --strict allstring.ts
  node allstring.ts
```

```task
id: mt-syntax-reveal-missing
title: Prove the loop produces every key
goal: |
  Still in `~/lab/mapped-types`, write `missing.ts` with `type Copy<T> = { [K in keyof T]: T[K] }`, a `type Point = { x: number; y: number }` and `const p: Copy<Point> = { x: 1 }`, which leaves out `y` on purpose.

  Run `tsc --noEmit missing.ts` and confirm that the error names the missing key `y`. That shows the mapped type produced a member for every key of `Point`:

  ```
  missing.ts(3,7): error TS2741: Property 'y' is missing in type '{ x: number; }' but required in type 'Copy<Point>'.
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The identity map `{ [K in keyof T]: T[K] }` keeps every key of `Point`, and both keys are required there.'
  - 'Leave `y` out of the object literal to trigger the error.'
  - 'The error mentions the missing property by name.'
checks:
  - name: The error names the missing key y
    run: cd /home/learner/lab/mapped-types && tsc --noEmit missing.ts 2>&1 | grep -q "Property 'y' is missing" && echo ok
    expect: ok
solution: |
  cd ~/lab/mapped-types
  cat > missing.ts <<'EOF'
  type Copy<T> = { [K in keyof T]: T[K] }
  type Point = { x: number; y: number }
  const p: Copy<Point> = { x: 1 }
  EOF
  tsc --noEmit missing.ts
```
