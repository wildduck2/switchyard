---
id: keyof-and-unions
title: "keyof and unions"
summary: "`keyof` of a union is the surprise that teaches the rest: `keyof (A | B)` is only the keys *both* members share, not all of them. That is the same rule that lets you read only shared properties off a union value — if a key is not on every member, the compiler cannot promise it is there. An intersection is the mirror image: `keyof (A & B)` is *every* key from both. Formally, `keyof` distributes as `keyof (A | B) = keyof A & keyof B` and `keyof (A & B) = keyof A | keyof B`. This lesson reads both, ties the union case to member access on a union value, and leaves you able to predict either."
minutes: 22
objectives:
  - "Read `keyof (A | B)` as the keys shared by every member"
  - "Read `keyof (A & B)` as every key from both members"
  - "State the distributive rule: `keyof` turns `|` into `&` and `&` into `|`"
  - "Connect `keyof` of a union to which members a union value exposes"
  - "Predict the key type of a union or intersection without the compiler"
sources:
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Unions and Intersection Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "TypeScript Handbook: Object Types — intersections"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
    kind: docs
    note: "What an intersection type `A & B` means — a value that is both, carrying every member of each. The ground for why `keyof (A & B)` collects all keys."
  - title: "TypeScript Handbook: Narrowing a union"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
    kind: reference
    note: "The companion idea: a union value exposes only shared members until you narrow it. The module [[narrowing]] is where that is developed; this lesson connects it to `keyof`."
---

## A union keeps only the shared keys

Make two object types with one key in common, union them, and take `keyof`. The result is not all the keys — it is only the one they share:

```console runnable
$ cd ~/lab/keyof-and-indexed-access

$ cat > un.ts <<'EOF'
type A = { id: number; name: string }
type B = { id: number; age: number }
const u: keyof (A | B) = "name"
const i: keyof (A & B) = "zzz"
EOF

$ tsc --noEmit un.ts
un.ts(3,7): error TS2322: Type '"name"' is not assignable to type '"id"'.
un.ts(4,7): error TS2322: Type '"zzz"' is not assignable to type '"age" | "id" | "name"'.
```

Read the two errors. `keyof (A | B)` is just `"id"` — the only key present on **both** `A` and `B`. `"name"` is on `A` but not `B`, so it is not a key of the union. Meanwhile `keyof (A & B)` is `"age" | "id" | "name"` — **every** key from both types, because an `A & B` value has all of them.

The union result feels backwards until you see why. A value typed `A | B` might be an `A` or might be a `B`; the compiler does not know which. So the only keys it can promise are the ones that exist no matter which — the shared keys. `keyof (A | B)` is exactly that promise.

```quiz
id: union-keyof
question: "Given `type A = { x: number; y: number }` and `type B = { y: number; z: number }`, what is `keyof (A | B)`?"
options:
  - text: "`\"y\"` — the only key present on both members"
    correct: true
  - "`\"x\" | \"y\" | \"z\"` — every key"
  - "`\"x\" | \"z\"` — the keys not shared"
  - "`never`"
explain: "`keyof` of a union is the keys shared by every member, because a union value could be any member. Only `y` is on both `A` and `B`. The full set `\"x\" | \"y\" | \"z\"` is what `keyof (A & B)` gives."
```

## The same rule as member access

This is not a special case to memorise on its own — it is the `keyof` form of a rule you already met with union values. A value typed `A | B` only lets you read the properties every member has:

```console runnable
$ cat > access.ts <<'EOF'
type A = { id: number; name: string }
type B = { id: number; age: number }
declare const x: A | B
console.log(x.id)
console.log(x.name)
EOF

$ tsc --noEmit access.ts
access.ts(5,15): error TS2339: Property 'name' does not exist on type 'A | B'.
  Property 'name' does not exist on type 'B'.
```

`x.id` is fine — `id` is on both. `x.name` is `TS2339`, and the compiler spells out why: `name` does not exist on `B`, so it cannot exist on `A | B`. The set of properties you may read off `x` is exactly `keyof (A | B)` — the shared keys. The key operator and the member-access rule are two views of the same fact: a union only guarantees what every member guarantees.

## The distributive rule

There is a tidy way to state both cases. `keyof` distributes over a union and an intersection by *swapping* them:

```text
keyof (A | B)  =  keyof A & keyof B      (the keys in both → shared keys)
keyof (A & B)  =  keyof A | keyof B      (the keys in either → all keys)
```

A union of types becomes an intersection of their key sets, and an intersection of types becomes a union of their key sets. The intersection of `keyof A` and `keyof B` is the keys they have in common; the union is all keys from either. That is why `keyof (A | B)` shrinks to the shared keys and `keyof (A & B)` grows to all of them. Hold the rule and you never have to run the compiler to predict either.

```quiz
id: union-distribute
question: "By the distributive rule, `keyof (A & B)` is equal to what?"
options:
  - text: "`keyof A | keyof B` — the union of both key sets"
    correct: true
  - "`keyof A & keyof B` — the shared keys"
  - "`keyof A` only"
  - "`never`"
explain: "`keyof` swaps the operator: an intersection of types becomes a union of key sets. `keyof (A & B)` is `keyof A | keyof B`, every key from either type. The union case is the one that becomes an intersection."
```

```mistakes
- **Expecting `keyof (A | B)` to list every key.** It lists only the *shared* keys, because a union value could be any member. All keys come from the intersection, `keyof (A & B)`.
- **Swapping the two cases.** The union of *types* gives the intersection of *keys* (shared), and the intersection of types gives the union of keys (all). `keyof` flips the operator.
- **Forgetting the member-access link.** If you cannot read `x.name` off an `A | B` value, then `"name"` is not in `keyof (A | B)`. The two rules always agree.
- **Thinking a non-shared key is simply dropped silently.** It is a real `TS2339` when you access it and absent from the union's `keyof`. The compiler never invents a key that is not on every member.
```

## Practice

```task
id: union-shared-keys
title: Read the shared keys of a union
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `shared.ts` with `type Dog = { name: string; legs: number }`, `type Bird = { name: string; wings: number }`, and a line `const k: keyof (Dog | Bird) = "legs"` using a key that is not on both.

  Run `tsc --noEmit shared.ts` and confirm `keyof (Dog | Bird)` is only the shared key `"name"`:

  ```
  shared.ts(3,7): error TS2322: Type '"legs"' is not assignable to type '"name"'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - '`legs` is on `Dog` but not `Bird`, so it is not a key of the union.'
  - 'The only shared key is `name`.'
  - 'The error prints the shared-key type the union allows.'
checks:
  - name: The union keyof is only the shared key
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit shared.ts 2>&1 | grep -q "assignable to type '\"name\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > shared.ts <<'EOF'
  type Dog = { name: string; legs: number }
  type Bird = { name: string; wings: number }
  const k: keyof (Dog | Bird) = "legs"
  EOF
  tsc --noEmit shared.ts
```

```task
id: union-all-keys
title: Read every key of an intersection
goal: |
  Still in `~/lab/keyof-and-indexed-access`, write `all.ts` with the same `Dog` and `Bird` types and a line `const k: keyof (Dog & Bird) = "beak"` using a key neither type has.

  Run `tsc --noEmit all.ts` and confirm `keyof (Dog & Bird)` is every key from both types:

  ```
  all.ts(3,7): error TS2322: Type '"beak"' is not assignable to type '"legs" | "name" | "wings"'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'An intersection `Dog & Bird` has every key from both: `name`, `legs`, `wings` (three distinct, since `name` is shared).'
  - 'The printed union is sorted alphabetically.'
  - '`"beak"` is on neither type, so it is rejected and the full key set is printed.'
checks:
  - name: The intersection keyof is every key from both
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit all.ts 2>&1 | grep -q '"legs" | "name" | "wings"' && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > all.ts <<'EOF'
  type Dog = { name: string; legs: number }
  type Bird = { name: string; wings: number }
  const k: keyof (Dog & Bird) = "beak"
  EOF
  tsc --noEmit all.ts
```
