---
id: looking-up-nested-types
title: "Looking up nested types"
summary: "Indexed access chains. If `Company[\"ceo\"]` is an object type, you index it again: `Company[\"ceo\"][\"name\"]` reaches the type of a property two levels down. Mix in the `number` index and you can step through an array of objects — `Company[\"staff\"][number][\"role\"]` is the type of the `role` field on each staff member. This lesson chains indexed access to reach deep member types, combines it with `number` to cross arrays, and shows why pulling a nested type this way beats copying the type out by hand: it stays correct when the source type changes."
minutes: 22
objectives:
  - "Chain indexed access to read a member two or more levels deep"
  - "Cross an array of objects with `[number]` mid-chain"
  - "Read a deep type out of a declaration file without a deliberate error"
  - "Explain why a derived nested type tracks changes to its source"
  - "Keep a chain valid by indexing only keys each level actually has"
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
    note: "The overview of the whole family of type operators — `keyof`, indexed access, conditional and mapped types — that let one type be derived from another. Nested lookup is the simplest member of that family."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Nested object and array types — the shapes a lookup chain walks through. A refresher if a `{ ... }[]` property type is unfamiliar."
---

## Indexing goes as deep as the type

An indexed access returns a type. If that type is itself an object, you can index it again — the brackets chain, left to right, the same way `a.b.c` chains on a value. Each step reaches one level deeper. The clean way to read the result is a declaration file, because a value's inferred type resolves every link in the chain:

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

Three chains, three resolved types. `c["ceo"]["name"]` walked into the `ceo` object and read `name`, giving `string`. `c["ceo"]["age"]` gave `number`. And `c["staff"][0]["role"]` indexed the `staff` array at slot `0`, then read `role` off that element — `string`. The chain is as long as the nesting; each bracket peels one layer.

```quiz
id: nest-chain
question: "Given `type T = { a: { b: { c: number } } }`, what is `T[\"a\"][\"b\"][\"c\"]`?"
options:
  - text: "`number` — the chain reaches three levels down"
    correct: true
  - "`{ c: number }`"
  - "`\"c\"`"
  - "`{ b: { c: number } }`"
explain: "Each indexed access returns the type at that key, which you index again. `T[\"a\"]` is `{ b: { c: number } }`, `T[\"a\"][\"b\"]` is `{ c: number }`, and one more step reaches `number`."
```

## Crossing an array mid-chain

The `number` index is a link like any other. Put it in the middle of a chain to step from an array of objects into the element type, then keep going. Index a *type* this time, and reveal the result with a mismatch:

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

`Company["ceo"]["age"]` is `number`, so the string `"old"` is rejected. `Company["staff"][number]["role"]` is `string` — the chain went `staff` (an array), `[number]` (one element, `{ name: string; role: string }`), `["role"]` (`string`) — so the number `7` is rejected. The `[number]` in the middle is what crosses the array; without it you would be trying to read `role` off the array itself, which has no such key.

## Why derive instead of copy

You could write `type Role = string` by hand and save yourself the chain. The reason not to: a derived type stays correct. If `Company` changes `role` to a union like `"admin" | "staff"`, then `Company["staff"][number]["role"]` becomes that union automatically, everywhere you used it. A hand-copied `string` would silently fall out of date. Deriving a nested type with indexed access is how you say "this type is *defined as* that member of that type" — one source of truth, and the chain tracks it.

```mistakes
- **Forgetting `[number]` when a link is an array.** `Company["staff"]["role"]` is an error — `staff` is an array, which has no `role` key. Cross it with `[number]` first: `Company["staff"][number]["role"]`.
- **Copying a nested type by hand.** Writing `type Role = string` duplicates a fact. Derive it with the chain so it tracks changes to the source type.
- **Indexing a key a level does not have.** Each bracket must name a real key of the type at that point in the chain, or it is `TS2339`/`TS2538`. Check the shape at each step.
- **Reading the chain right to left.** Indexed access chains apply left to right, like property access on a value. `T[\"a\"][\"b\"]` means `(T[\"a\"])[\"b\"]`.
```

## Practice

```task
id: nest-read-deep
title: Read a type two levels down
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `deep.ts` with a type `Order = { id: number; customer: { name: string; vip: boolean } }`, a `declare const o: Order`, and a `const vip = o["customer"]["vip"]`.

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
  Still in `~/lab/keyof-and-indexed-access`, write `cross.ts` with a type `Team = { members: { name: string; active: boolean }[] }` and a line `const who: Team["members"][number]["name"] = 42` that deliberately assigns a number to the derived `name` type.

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
