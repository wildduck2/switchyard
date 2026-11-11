---
id: indexed-access-types
title: "Indexed access types"
summary: "If `keyof T` gives you a key, indexed access `T[K]` gives you the *type stored at* that key — `User[\"id\"]` is `number`. The bracket takes a type and a key type and returns the member type, and the key can be a union (`User[\"id\" | \"name\"]` is `number | string`) or `keyof T` to get every value type at once. For arrays and tuples the special key `number` reaches the element type: `string[][number]` is `string`, and a tuple indexed by `number` is the union of its slots. This lesson reads member types out of object, array and tuple types, and meets the error you get for a key that is not there."
minutes: 24
objectives:
  - "Read a member's type with `T[K]`"
  - "Index by a union of keys, and by `keyof T`, to get a union of value types"
  - "Reach an array's element type with `T[number]`"
  - "Index a tuple by `number` for the union of its slots, and by a literal for one slot"
  - "Recognise the error for indexing by a key a type does not have"
sources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript 2.1 release notes: keyof and lookup types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-1.html
    kind: reference
    note: "Where indexed access types (then called lookup types) and `keyof` were introduced together. The original statement of the `T[K]` rule and the `number` index for arrays."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Arrays, tuples and object types — the shapes indexed access reads from. Revisit if the tuple result `string | number | boolean` is unfamiliar."
---

## The type stored at a key

Indexed access looks exactly like reading a property, but in type space. Where a value expression `u.id` reads the *value*, a type expression `User["id"]` reads the *type* at that key. The square brackets take a type on the left and a key on the right, and hand back the member type.

The cleanest way to see it is to let a value carry the type and read the result out of a declaration file — no deliberate error needed, because a value's inferred type resolves fully:

```console runnable
$ cd ~/lab/keyof-and-indexed-access

$ cat > idx.ts <<'EOF'
type User = { id: number; name: string; admin: boolean }
declare const u: User
const theId = u["id"]
const theName = u["name"]
EOF

$ tsc --declaration --emitDeclarationOnly idx.ts

$ cat idx.d.ts
type User = {
    id: number;
    name: string;
    admin: boolean;
};
declare const u: User;
declare const theId: number;
declare const theName: string;
```

`u["id"]` resolved to `number` and `u["name"]` to `string` — the types the object stores at those keys. Note the key in the brackets is a *type*: `"id"` here is the string-literal type, not a runtime string. `User["id"]` and `u["id"]` read the same member type; one works on the type, the other on a value of it.

```quiz
id: idx-basic
question: "Given `type User = { id: number; name: string }`, what is `User[\"name\"]`?"
options:
  - text: "`string` — the type stored at the `name` key"
    correct: true
  - "`\"name\"` — the key as a literal"
  - "`number`"
  - "`keyof User`"
explain: "Indexed access `T[K]` returns the member type at key `K`. `User[\"name\"]` is the type of the `name` property, which is `string`. The key union `\"name\"` is what `keyof` produces, not what the lookup returns."
```

## Index by a union, or by keyof

The key does not have to be a single literal. Index by a *union* of keys and you get a union of the member types. Index by `keyof T` and you get the union of **every** value type in the object — a useful idiom for "any value this type can hold." Reveal both with a deliberate mismatch:

```console runnable
$ cat > members.ts <<'EOF'
type User = { id: number; name: string; admin: boolean }
const a: User["id" | "name"] = true
const b: User[keyof User] = {}
EOF

$ tsc --noEmit members.ts
members.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
members.ts(3,7): error TS2322: Type '{}' is not assignable to type 'string | number | boolean'.
```

`User["id" | "name"]` is `string | number` — the member types at those two keys, joined. `User[keyof User]` is `string | number | boolean` — every value type in the object, because `keyof User` is all the keys and indexing by all of them collects all the values. That `T[keyof T]` pattern is how you say "the type of any value in `T`."

## Arrays and tuples: the number index

An array type stores its elements at numeric indices, so you reach the element type with the key `number`. `T[number]` means "the type of an element read by any numeric index":

```console runnable
$ cat > arrays.ts <<'EOF'
type Scores = number[]
const s: Scores[number] = "x"
type Row = [string, number, boolean]
const r: Row[number] = {}
const first: Row[0] = 99
EOF

$ tsc --noEmit arrays.ts
arrays.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
arrays.ts(4,7): error TS2322: Type '{}' is not assignable to type 'string | number | boolean'.
arrays.ts(5,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

Three results to read. `Scores[number]` is `number` — the element type of a `number[]`. For the tuple `Row`, `Row[number]` is `string | number | boolean`, the union of all its slots, because any numeric index could land on any slot. But index a tuple by a *literal* number and you get that one slot: `Row[0]` is `string`, the first element's type exactly. A literal index is precise; the `number` index is the union.

```quiz
id: idx-number
question: "Given `type Row = [string, number]`, what is `Row[number]`?"
options:
  - text: "`string | number` — the union of all tuple slots"
    correct: true
  - "`string` — the first slot"
  - "`number` — the index type"
  - "`[string, number]`"
explain: "Indexing a tuple by the `number` key gives the union of every slot's type, because any numeric index could reach any slot. To get one slot, index by a literal: `Row[0]` is `string`, `Row[1]` is `number`."
```

## A key that is not there

If you index by a literal key the type does not have, that is an error — the same protection you get reading a missing property off a value:

```console runnable
$ cat > bad.ts <<'EOF'
type User = { id: number; name: string }
type Nope = User["email"]
EOF

$ tsc --noEmit bad.ts
bad.ts(2,18): error TS2339: Property 'email' does not exist on type 'User'.
```

`User["email"]` is `TS2339` — `email` is not a key of `User`, so there is no member type to read. This is why a generic lookup constrains its key with `K extends keyof T`: it guarantees the key is real before the `T[K]` is formed, which a later lesson in this module, building helpers with `keyof`, builds on.

```mistakes
- **Confusing `T[K]` with `keyof T`.** `keyof T` gives the keys (`"id" | "name"`); `T[K]` gives the value type at a key (`number`). They are opposite ends of the same lookup.
- **Thinking the bracket key is a runtime string.** In `User["id"]` the `"id"` is a string-literal *type*. Indexed access happens entirely at compile time and emits nothing.
- **Expecting `Tuple[number]` to be one slot.** It is the union of *all* slots. Index by a literal (`Tuple[0]`) when you want a specific element's type.
- **Indexing by a key that might not exist.** A literal key the type lacks is `TS2339`. In a generic, constrain the key with `K extends keyof T` so the lookup is always valid.
```

## Practice

```task
id: idx-read-member
title: Read a member type out of a declaration
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `member.ts` with a type `Account = { balance: number; owner: string; frozen: boolean }`, a `declare const acc: Account`, and a `const bal = acc["balance"]`.

  Emit a declaration file and confirm the compiler resolved `bal` to `number` — the member type at the `balance` key:

  ```
  declare const bal: number;
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'Use `declare const acc: Account` so no value or runtime code is needed.'
  - 'Index the value: `const bal = acc["balance"]`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly member.ts` and read `member.d.ts`.'
checks:
  - name: The declaration resolves the member type to number
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --declaration --emitDeclarationOnly member.ts && grep -qE 'bal.*number' member.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > member.ts <<'EOF'
  type Account = { balance: number; owner: string; frozen: boolean }
  declare const acc: Account
  const bal = acc["balance"]
  EOF
  tsc --declaration --emitDeclarationOnly member.ts
  cat member.d.ts
```

```task
id: idx-element-type
title: Reach an element type with the number index
goal: |
  Still in `~/lab/keyof-and-indexed-access`, write `elem.ts` with a type `Line = [string, number]` and a line `const slot: Line[number] = true` that deliberately assigns a wrong value to the tuple's `number` index.

  Run `tsc --noEmit elem.ts` and confirm the error prints the union of the tuple's slots:

  ```
  elem.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - '`Line[number]` is the union of every slot type, here `string | number`.'
  - 'A `boolean` is neither, so the assignment is rejected.'
  - 'The error prints the resolved union, proving what `Line[number]` is.'
checks:
  - name: The number index resolves to the union of slots
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit elem.ts 2>&1 | grep -q "type 'string | number'" && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > elem.ts <<'EOF'
  type Line = [string, number]
  const slot: Line[number] = true
  EOF
  tsc --noEmit elem.ts
```
