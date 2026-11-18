---
id: indexed-access-types
title: "Indexed access types"
summary: "If `keyof T` gives you a key, the indexed access `T[K]` gives you the type stored at that key, so `User[\"id\"]` is `number`. The brackets take a type and a key type and return the member type. The key can be a union, so `User[\"id\" | \"name\"]` is `string | number`, or it can be `keyof T`, which gives every value type at once. For arrays and tuples the key `number` reaches the element type. `string[][number]` is `string`, and a tuple indexed by `number` is the union of its slots. This lesson reads member types out of object, array and tuple types and shows the error for a key that is not there."
minutes: 24
objectives:
  - "Read a member's type with `T[K]`"
  - "Index by a union of keys or by `keyof T` to get a union of value types"
  - "Reach an array's element type with `T[number]`"
  - "Index a tuple by `number` for the union of its slots, and by a literal for one slot"
  - "Recognize the error for indexing by a key a type does not have"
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
    note: "The release that introduced `keyof` together with indexed access types, which it called lookup types. It states the `T[K]` rule, with examples on object and array types."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Arrays, tuples and object types, the shapes an indexed access reads from. Read it again if the tuple result `string | number | boolean` is unfamiliar."
---

## The type stored at a key

An indexed access looks like reading a property, but it works on types. The value expression `u.id` reads a value, and the type expression `User["id"]` reads the type stored at that key. The square brackets take a type on the left and a key on the right and give back the member type.

To see the result, read a property off a value of the type and look at the declaration file. The compiler writes each inferred type out in full, so no error is needed:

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

`u["id"]` resolved to `number` and `u["name"]` to `string`, the types the object stores at those keys. In the type `User["id"]`, the key `"id"` is a string literal type, not a runtime string. `User["id"]` and `u["id"]` give the same member type, the first by working on the type and the second by reading a value of it.

```quiz
id: idx-basic
question: "Given `type User = { id: number; name: string }`, what is `User[\"name\"]`?"
options:
  - text: "`string`, the type stored at the `name` key"
    correct: true
  - "`\"name\"`, the key as a literal"
  - "`number`, the type of the first property"
  - "`keyof User`, the type of every key"
explain: "An indexed access `T[K]` returns the member type at key `K`. `User[\"name\"]` is the type of the `name` property, which is `string`. The literal `\"name\"` is the key, the kind of type `keyof` produces, and not what the lookup returns."
```

## Index by a union or by keyof

The key does not have to be a single literal. Index by a union of keys and you get a union of the member types. Index by `keyof T` and you get the union of every value type in the object, the type of any value the object can hold. A deliberate mismatch shows both:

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

`User["id" | "name"]` is `string | number`, the member types at those two keys joined into a union. `User[keyof User]` is `string | number | boolean`, every value type in the object, because `keyof User` is all the keys and indexing by all of them collects all the value types. The pattern `T[keyof T]` means the type of any value in `T`.

## Arrays and tuples use the number index

An array type stores its elements at numeric indexes, so the key `number` reaches the element type. `T[number]` is the type of an element read at any numeric index:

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

There are three results. `Scores[number]` is `number`, the element type of a `number[]`. For the tuple `Row`, `Row[number]` is `string | number | boolean`, the union of all its slots, because any numeric index could land on any slot. Index a tuple by a literal number and you get that one slot, so `Row[0]` is `string`, the type of the first element. A literal index gives one slot, and the `number` index gives the union.

```quiz
id: idx-number
question: "Given `type Row = [string, number]`, what is `Row[number]`?"
options:
  - text: "`string | number`, the union of all tuple slots"
    correct: true
  - "`string`, the type of the first slot"
  - "`number`, the type of the index"
  - "`[string, number]`, the tuple itself"
explain: "Indexing a tuple by the `number` key gives the union of every slot's type, because any numeric index could reach any slot. To get one slot, index by a literal, so `Row[0]` is `string` and `Row[1]` is `number`."
```

## A key that is not there

Indexing by a literal key the type does not have is an error, the same protection you get when you read a missing property off a value:

```console runnable
$ cat > bad.ts <<'EOF'
type User = { id: number; name: string }
type Nope = User["email"]
EOF

$ tsc --noEmit bad.ts
bad.ts(2,18): error TS2339: Property 'email' does not exist on type 'User'.
```

`User["email"]` is `TS2339`, because `email` is not a key of `User` and there is no member type to read. This is why a generic lookup constrains its key with `K extends keyof T`. The constraint makes sure the key is real before `T[K]` is formed, and the building-helpers-with-keyof lesson later in this module builds on it.

```mistakes
- **Confusing `T[K]` with `keyof T`.** `keyof T` gives the keys, such as `"id" | "name"`, and `T[K]` gives the value type at a key, such as `number`. They are the two ends of the same lookup.
- **Thinking the bracket key is a runtime string.** In `User["id"]` the `"id"` is a string literal type. An indexed access type exists only at compile time and emits nothing.
- **Expecting `Tuple[number]` to be one slot.** It is the union of all the slots. Index by a literal, as in `Tuple[0]`, when you want the type of one element.
- **Indexing by a key that might not exist.** A literal key the type lacks is `TS2339`. In a generic, constrain the key with `K extends keyof T` so the lookup is always valid.
```

## Practice

```task
id: idx-read-member
title: Read a member type out of a declaration
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `member.ts` with a type `Account = { balance: number; owner: string; frozen: boolean }`, a `declare const acc: Account` and a `const bal = acc["balance"]`.

  Emit a declaration file and confirm the compiler resolved `bal` to `number`, the member type at the `balance` key:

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
  Still in `~/lab/keyof-and-indexed-access`, write `elem.ts` with a type `Line = [string, number]` and a line `const slot: Line[number] = true`, which gives a variable of that type a value it cannot hold.

  Run `tsc --noEmit elem.ts` and confirm the error prints the union of the tuple's slots:

  ```
  elem.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - '`Line[number]` is the union of every slot type, here `string | number`.'
  - 'A `boolean` is neither, so the assignment is rejected.'
  - 'The error prints the resolved union, which shows what `Line[number]` is.'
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
