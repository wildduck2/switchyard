---
id: looking-up-nested-types
title: "Looking up nested types"
summary: "Indexed access types chain. If `Company[\"ceo\"]` is an object type, you can index it again, and `Company[\"ceo\"][\"name\"]` reaches the type of a property two levels down. Add the `number` index and you can step through an array of objects, so `Company[\"staff\"][number][\"role\"]` is the type of the `role` field on each staff member. This lesson chains indexed access to reach deep member types, combines it with `number` to cross arrays and shows why reading a nested type this way is better than copying it out by hand, because it stays correct when the source type changes."
minutes: 22
objectives:
  - "Chain indexed access to read a member two or more levels deep"
  - "Cross an array of objects with `[number]` mid-chain"
  - "Read a deep type out of a declaration file without a deliberate error"
  - "Explain why a derived nested type tracks changes to its source"
  - "Keep a chain valid by indexing only keys that each level has"
sources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: docs
    note: "The overview of the type operators that derive one type from another, such as `keyof`, indexed access, conditional types and mapped types. A nested lookup is the simplest use of them."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Nested object and array types, the shapes a lookup chain walks through. Read it if a `{ ... }[]` property type is unfamiliar."
---

## Indexing goes as deep as the type

An indexed access returns a type. If that type is itself an object, you can index it again. The brackets chain from left to right, the same way `a.b.c` chains on a value, and each step reaches one level deeper. A declaration file is the easiest way to read the result, because it shows each inferred type with every link of the chain resolved:

```console runnable
$ cd ~/lab/keyof-and-indexed-access

$ cat > nest.ts <<'EOF'
type Company = {
  name: string
  ceo: { name: string; age: number }
  staff: { name: string; role: string }[]
}
declare const c: Company
const ceoName = c["ceo"]["name"]
const ceoAge = c["ceo"]["age"]
const firstRole = c["staff"][0]["role"]
EOF

$ tsc --declaration --emitDeclarationOnly nest.ts

$ cat nest.d.ts
type Company = {
    name: string;
    ceo: {
        name: string;
        age: number;
    };
    staff: {
        name: string;
        role: string;
    }[];
};
declare const c: Company;
declare const ceoName: string;
declare const ceoAge: number;
declare const firstRole: string;
```

Each chain resolved to one type. `c["ceo"]["name"]` went into the `ceo` object and read `name`, giving `string`. `c["ceo"]["age"]` gave `number`. `c["staff"][0]["role"]` indexed the `staff` array at index `0` and then read `role` off that element, giving `string`. A chain can be as long as the nesting, and each bracket goes one level down.

```quiz
id: nest-chain
question: "Given `type T = { a: { b: { c: number } } }`, what is `T[\"a\"][\"b\"][\"c\"]`?"
options:
  - text: "`number`, because the chain reaches three levels down"
    correct: true
  - "`{ c: number }`, the object that holds `c`"
  - "`\"c\"`, the last key in the chain"
  - "`{ b: { c: number } }`, the type at `a`"
explain: "Each indexed access returns the type at that key, which you index again. `T[\"a\"]` is `{ b: { c: number } }`, `T[\"a\"][\"b\"]` is `{ c: number }`, and one more step reaches `number`."
```

## Crossing an array mid-chain

The `number` index is a link like any other. Put it in the middle of a chain to step from an array of objects into the element type, and then keep going. This time the chain indexes a type rather than a value, and a mismatch shows the result:

```console runnable
$ cat > nest2.ts <<'EOF'
type Company = {
  name: string
  ceo: { name: string; age: number }
  staff: { name: string; role: string }[]
}
const a: Company["ceo"]["age"] = "old"
const b: Company["staff"][number]["role"] = 7
EOF

$ tsc --noEmit nest2.ts
nest2.ts(6,7): error TS2322: Type 'string' is not assignable to type 'number'.
nest2.ts(7,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`Company["ceo"]["age"]` is `number`, so the string `"old"` is rejected. `Company["staff"][number]["role"]` is `string`, so the number `7` is rejected. That chain went from `staff`, an array, through `[number]`, one element of type `{ name: string; role: string }`, to `["role"]`, which is `string`. The `[number]` in the middle crosses the array. Without it you would be reading `role` off the array itself, which has no such key.

## Why derive instead of copy

You could write `type Role = string` by hand and skip the chain. The reason not to is that a derived type stays correct. If `Company` changes `role` to a union such as `"admin" | "staff"`, then `Company["staff"][number]["role"]` becomes that union everywhere you used it. A hand-copied `string` would fall out of date without any error. Deriving a nested type with indexed access defines it as that member of that type, so there is one source of truth and the chain follows it.

```mistakes
- **Forgetting `[number]` when a link is an array.** `Company["staff"]["role"]` is `TS2339`, because `staff` is an array and an array has no `role` key. Cross it with `[number]` first, as in `Company["staff"][number]["role"]`.
- **Copying a nested type by hand.** Writing `type Role = string` duplicates a fact. Derive it with the chain so it tracks changes to the source type.
- **Indexing a key a level does not have.** Each bracket must name a real key of the type at that point in the chain. A missing key is `TS2339`, and a type that cannot be a key at all, such as `boolean`, is `TS2538`.
- **Reading the chain right to left.** Indexed access chains apply left to right, like property access on a value. `T["a"]["b"]` means `(T["a"])["b"]`.
```

## Practice

```task
id: nest-read-deep
title: Read a type two levels down
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `deep.ts` with a type `Order = { id: number; customer: { name: string; vip: boolean } }`, a `declare const o: Order` and a `const vip = o["customer"]["vip"]`.

  Emit a declaration file and confirm the compiler reached the `vip` field two levels down and resolved it to `boolean`:

  ```
  declare const vip: boolean;
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'Chain the brackets: `o["customer"]["vip"]`.'
  - 'Use `declare const o: Order` so no runtime value is needed.'
  - 'Read `deep.d.ts` after emitting.'
checks:
  - name: The chained lookup resolves to boolean
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --declaration --emitDeclarationOnly deep.ts && grep -qE 'vip.*boolean' deep.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > deep.ts <<'EOF'
  type Order = { id: number; customer: { name: string; vip: boolean } }
  declare const o: Order
  const vip = o["customer"]["vip"]
  EOF
  tsc --declaration --emitDeclarationOnly deep.ts
  cat deep.d.ts
```

```task
id: nest-cross-array
title: Reach into an array of objects
goal: |
  Still in `~/lab/keyof-and-indexed-access`, write `cross.ts` with a type `Team = { members: { name: string; active: boolean }[] }` and a line `const who: Team["members"][number]["name"] = 42` that deliberately gives a variable of the derived `name` type a number.

  Run `tsc --noEmit cross.ts` and confirm the chain crossed the array and reached `string`:

  ```
  cross.ts(2,7): error TS2322: Type 'number' is not assignable to type 'string'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'Cross the array with `[number]`: `Team["members"][number]["name"]`.'
  - 'That type resolves to `string`, so the number `42` is rejected.'
  - 'Without `[number]` you would be indexing the array type, which has no `name` key.'
checks:
  - name: The chain crosses the array and resolves to string
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit cross.ts 2>&1 | grep -q "Type 'number' is not assignable to type 'string'" && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > cross.ts <<'EOF'
  type Team = { members: { name: string; active: boolean }[] }
  const who: Team["members"][number]["name"] = 42
  EOF
  tsc --noEmit cross.ts
```
