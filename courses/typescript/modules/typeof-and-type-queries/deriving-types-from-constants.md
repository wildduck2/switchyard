---
id: deriving-types-from-constants
title: "Deriving types from constants"
summary: "With `as const` and `typeof`, a single literal value becomes the source of a precise type. `as const` freezes an array or object into readonly literal types, and `typeof` reads that type back. Indexing it, with `typeof ARR[number]` for an array or `typeof OBJ[keyof typeof OBJ]` for an object, collapses it into the union of its values. This lesson derives a union of string literals from a `const` array and a union of number literals from a `const` object, so the list of allowed values lives in exactly one place."
minutes: 25
objectives:
  - "Freeze a value into readonly literal types with `as const`"
  - "Derive the element union of a tuple with `typeof ARR[number]`"
  - "Derive the value union of an object with `typeof OBJ[keyof typeof OBJ]`"
  - "Explain why `as const` is what makes the union literal rather than wide"
  - "Keep a list and its type in one place instead of two"
sources:
  - title: "TypeScript 3.4 release notes: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
  - title: "TypeScript Handbook: The typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
resources:
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: reference
    note: "`typeof OBJ[keyof typeof OBJ]` uses `keyof`, which [[keyof-and-indexed-access]] covers in full. This lesson is where the two operators first combine in this module."
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: docs
    note: "What a literal type is, and why a `const` keeps one while a `let` widens it. `as const` keeps the literals of array and object members in the same way."
---

## as const makes the type literal

By default the compiler widens the contents of an array or object literal: `["a", "b"]` is inferred as `string[]`, and `{ code: 200 }` as `{ code: number }`. That is the wrong starting point for deriving a precise union, because `string[]` has lost the exact strings. The `as const` assertion stops the widening. Emit a declaration file and compare:

```console runnable
$ mkdir -p ~/lab/typeof-and-type-queries

$ cd ~/lab/typeof-and-type-queries

$ cat > froze.ts <<'EOF'
const ROLES = ["admin", "editor", "guest"] as const
const plain = ["admin", "editor", "guest"]
EOF

$ tsc --declaration --emitDeclarationOnly froze.ts

$ cat froze.d.ts
declare const ROLES: readonly ["admin", "editor", "guest"];
declare const plain: string[];
```

With `as const`, `ROLES` is `readonly ["admin", "editor", "guest"]`, a readonly tuple that remembers each exact string. Without it, `plain` is `string[]`, and the specific values are gone. The frozen version is the one to derive from. [[enums-and-const]] covers `as const` objects as a pattern of their own, and here the goal is to turn one into a union.

## The element union of an array

A tuple type is indexed by `number` to get the union of its elements. Apply that to `typeof ROLES` and you get the union of the role strings:

```console runnable
$ cat > roleunion.ts <<'EOF'
const ROLES = ["admin", "editor", "guest"] as const
const badRole: typeof ROLES[number] = "owner"
EOF

$ tsc --noEmit roleunion.ts
roleunion.ts(2,7): error TS2322: Type '"owner"' is not assignable to type '"admin" | "editor" | "guest"'.
```

Read `typeof ROLES[number]` from the inside out. `typeof ROLES` is the readonly tuple, and `[number]` asks for the type at any numeric index, which is the union of every slot, `"admin" | "editor" | "guest"`. The literal `"owner"` is not in it, so the assignment fails and the error prints the derived union. The list of roles now exists once, as the array `ROLES`, and the type is computed from it.

```quiz
id: dc-array-union
question: "Given `const C = [\"x\", \"y\"] as const`, what is `typeof C[number]`?"
options:
  - text: "`\"x\" | \"y\"`, the union of the tuple's element types"
    correct: true
  - "`readonly [\"x\", \"y\"]`, the tuple type itself"
  - "`string`, the widened element type"
  - "`number`, the index type"
explain: "`typeof C` is the readonly tuple `readonly [\"x\", \"y\"]`. Indexing a tuple by `number` gives the union of all its slots, so `typeof C[number]` is `\"x\" | \"y\"`. The `as const` is what keeps the strings literal rather than widening to `string`."
```

## The value union of an object

For an object, the keys and the values are different sets. To collect the values, index `typeof OBJ` by all its keys, which is the set `keyof typeof OBJ`. So `typeof OBJ[keyof typeof OBJ]` is the union of every value type:

```console runnable
$ cat > statusunion.ts <<'EOF'
const STATUS = { ok: 200, notFound: 404 } as const
const badCode: typeof STATUS[keyof typeof STATUS] = 500
EOF

$ tsc --noEmit statusunion.ts
statusunion.ts(2,7): error TS2322: Type '500' is not assignable to type '200 | 404'.
```

Build `typeof STATUS[keyof typeof STATUS]` up in pieces. `typeof STATUS` is `{ readonly ok: 200; readonly notFound: 404 }`. `keyof typeof STATUS` is the key union `"ok" | "notFound"`. Indexing the type by that key union gives the union of the values at those keys: `200 | 404`. Because `STATUS` was frozen with `as const`, the values are the literals `200` and `404`, not the wide `number`, so `500` is correctly rejected.

```quiz
id: dc-object-values
question: "Why is it `typeof OBJ[keyof typeof OBJ]` and not `typeof OBJ[number]` to get an object's value union?"
options:
  - text: "An object is indexed by its keys, which `keyof typeof OBJ` supplies, and only a tuple is indexed by `number`"
    correct: true
  - "`typeof OBJ[number]` returns the keys, not the values"
  - "`[number]` works only under `strict` mode"
  - "They are the same, so either spelling works for an object"
explain: "A tuple has numeric indexes, so `[number]` reaches its slots. A plain object is indexed by its own keys, which are strings here. `keyof typeof OBJ` is that key union, and indexing by it collects the value types. `[number]` would not match an object's string keys."
```

## One source of truth, derived

Put the two halves together and you have a pattern: keep the data as a frozen `const` and derive the type beside it. Here the list of sizes is defined once, and the type that restricts a parameter is computed from it:

```console runnable
$ cat > rank.ts <<'EOF'
const SIZES = ["sm", "md", "lg"] as const
type Size = typeof SIZES[number]

function rank(s: Size): number {
  return SIZES.indexOf(s)
}

console.log(rank("md"))
EOF

$ node rank.ts
1
```

`Size` is `"sm" | "md" | "lg"`, derived from `SIZES`. `rank` accepts only those strings and uses the same `SIZES` array at runtime to find the index, so one definition serves both the type and the value. Add `"xl"` to the array and `Size` gains it with no other change.

```mistakes
- **Forgetting `as const`.** Without it, an array is `string[]` and an object's values widen to `number` or `string`. The derived union is then the wide type, not the literals, and it is useless as a closed set.
- **Using `[number]` on an object.** Numeric indexing is for arrays and tuples. For an object's values, index by `keyof typeof OBJ`.
- **Confusing keys and values.** `keyof typeof OBJ` is the union of the keys, and `typeof OBJ[keyof typeof OBJ]` is the union of the values. Decide which one you want.
- **Deriving from a `let`.** `typeof` reads the declared type, and a `let` has widened. Freeze the data in a `const ... as const`.
```

## Practice

```task
id: dc-derive-array-union
title: Derive a union from a const array
goal: |
  Work in `~/lab/typeof-and-type-queries`. Write `methods.ts` with `const METHODS = ["GET", "POST", "PUT"] as const`, a `type Method = typeof METHODS[number]` and a line `const bad: Method = "DELETE"` that uses a value not in the list.

  Run `tsc --noEmit methods.ts` and confirm that the error prints the derived union:

  ```
  methods.ts(3,7): error TS2322: Type '"DELETE"' is not assignable to type '"GET" | "POST" | "PUT"'.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Freeze the array with `as const` so the strings stay literal.'
  - 'Derive with `typeof METHODS[number]`.'
  - 'Assign `"DELETE"`, which is not a member, to force the union to print.'
checks:
  - name: The derived union rejects the outsider and prints the members
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit methods.ts 2>&1 | grep -q '"GET" | "POST" | "PUT"' && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > methods.ts <<'EOF'
  const METHODS = ["GET", "POST", "PUT"] as const
  type Method = typeof METHODS[number]
  const bad: Method = "DELETE"
  EOF
  tsc --noEmit methods.ts
```

```task
id: dc-derive-values
title: Derive and use a value union
goal: |
  Still in `~/lab/typeof-and-type-queries`, write `ports.ts` with `const PORTS = { http: 80, https: 443 } as const`, a `type Port = typeof PORTS[keyof typeof PORTS]` and a function `isSecure(p: Port): boolean` returning `p === 443`. Print `isSecure(443)`.

  The file must type-check, and running it must print exactly:

  ```
  true
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Freeze the object with `as const` so the values are `80` and `443`, not `number`.'
  - 'Derive the value union with `typeof PORTS[keyof typeof PORTS]`.'
  - '`isSecure(443)` is allowed because `443` is in the union.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit ports.ts && echo clean
    expect: clean
  - name: It derives the value union from the frozen object
    run: cd /home/learner/lab/typeof-and-type-queries && grep -qF 'typeof PORTS[keyof typeof PORTS]' ports.ts && echo ok
    expect: ok
  - name: Running it reports the secure port
    run: cd /home/learner/lab/typeof-and-type-queries && node ports.ts
    expect: 'true'
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > ports.ts <<'EOF'
  const PORTS = { http: 80, https: 443 } as const
  type Port = typeof PORTS[keyof typeof PORTS]
  function isSecure(p: Port): boolean {
    return p === 443
  }
  console.log(isSecure(443))
  EOF
  tsc --noEmit ports.ts
  node ports.ts
```
