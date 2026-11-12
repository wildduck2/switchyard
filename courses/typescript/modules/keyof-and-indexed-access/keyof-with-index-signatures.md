---
id: keyof-with-index-signatures
title: "keyof with index signatures"
summary: "An index signature like `{ [k: string]: number }` says \"any string key maps to a number,\" and `keyof` of it is not `string` — it is `string | number`, because JavaScript turns a numeric property access into a string one, so a string-keyed object accepts numeric keys too. A number index signature gives `number`, and a symbol one gives `symbol`. This lesson reads `keyof` for each kind of index signature, explains the `string | number` surprise, and draws the line between a raw index signature and the `Record` type, whose `keyof` is exactly the key type you gave it."
minutes: 22
objectives:
  - "Read `keyof` of a string, number and symbol index signature"
  - "Explain why a string index signature's `keyof` includes `number`"
  - "See an index signature absorb a type's declared keys"
  - "Contrast an index signature with `Record<K, V>`, whose `keyof` is `K`"
  - "Choose the shape that gives the key type you actually want"
sources:
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Index Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#index-signatures
  - title: "TypeScript Handbook: Record"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#recordkeys-type
resources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
    kind: reference
    note: "`Record<K, V>` is a mapped type over `K`, which is why its `keyof` is `K` exactly and not `string | number`. The module [[mapped-types]] is the full story; this lesson only needs the one consequence."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: docs
    note: "The runtime rule behind the surprise: a numeric property access is converted to a string, so `obj[0]` and `obj[\"0\"]` are the same property. That is why a string index signature admits numeric keys."
---

## The string index surprise

An index signature describes an object whose keys are open-ended: `{ [k: string]: number }` means "any string key, each holding a number." You might expect `keyof` of that to be `string`. It is not — it is `string | number`:

```console runnable
$ cd ~/lab/keyof-and-indexed-access

$ cat > sig.ts <<'EOF'
const a: keyof { [k: string]: number } = true
const b: keyof { [k: number]: number } = "s"
const c: keyof { [k: symbol]: number } = "s"
EOF

$ tsc --noEmit sig.ts
sig.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
sig.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
sig.ts(3,7): error TS2322: Type 'string' is not assignable to type 'symbol'.
```

Read the three. A **string** index signature's `keyof` is `string | number`. A **number** index signature's is `number`. A **symbol** index signature's is `symbol`. The number and symbol cases are unsurprising; the string case is the one to remember.

The reason is a runtime fact about JavaScript: object property keys are always strings (or symbols), and a *numeric* property access is silently converted to a string. `obj[0]` and `obj["0"]` read the same property. So an object that accepts any string key also, in effect, accepts any number key — and `keyof` reports both. The `number` in `string | number` is TypeScript being honest about what JavaScript allows.

```quiz
id: sig-string-keyof
question: "What is `keyof { [k: string]: boolean }`?"
options:
  - text: "`string | number` — a string index also admits numeric keys"
    correct: true
  - "`string` — the key type is `string`"
  - "`boolean` — the value type"
  - "`never`"
explain: "A numeric property access is coerced to a string at runtime, so an object with a string index signature accepts numeric keys too. `keyof` reflects that, giving `string | number`."
```

## An index signature absorbs declared keys

Put specific properties and a string index signature in the same type, and the index signature widens the key type: every value must fit the index signature, and `keyof` collapses to `string | number` rather than listing the named keys:

```console runnable
$ cat > mixed.ts <<'EOF'
const d: keyof { id: number; [k: string]: number } = true
EOF

$ tsc --noEmit mixed.ts
mixed.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
```

Even though `id` is named explicitly, `keyof` is `string | number`, not `"id" | string | number` — the literal `"id"` is already a `string`, so it adds nothing to the union. An index signature means "any key," and `keyof` cannot narrow that back to the handful you wrote. If you want `keyof` to list specific keys, do not add an index signature.

## Record is not an index signature

Here is the distinction that catches people. The `Record<K, V>` utility type *looks* like an index signature, but it is a **mapped type** over `K`, and its `keyof` is exactly `K` — no extra `number`:

```console runnable
$ cat > record.ts <<'EOF'
const e: keyof Record<string, number> = true
const f: keyof Record<"x" | "y", number> = "z"
EOF

$ tsc --noEmit record.ts
record.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string'.
record.ts(2,7): error TS2322: Type '"z"' is not assignable to type '"x" | "y"'.
```

`keyof Record<string, number>` is `string` — note there is no `| number` this time, unlike the raw `{ [k: string]: number }` above. And `keyof Record<"x" | "y", number>` is `"x" | "y"`, the exact literal keys you passed. The rule is simple and worth memorising: **`keyof Record<K, V>` is `K`.** When you want the key type you control, reach for `Record`; when you write a bare index signature, expect the `string | number` widening.

```quiz
id: sig-record
question: "What is `keyof Record<\"a\" | \"b\", number>`?"
options:
  - text: "`\"a\" | \"b\"` — `Record`'s `keyof` is exactly the key type you gave it"
    correct: true
  - "`string | number`"
  - "`number` — the value type"
  - "`string`"
explain: "`Record<K, V>` is a mapped type over `K`, so `keyof Record<K, V>` is `K`. Here that is the literal union `\"a\" | \"b\"`. A raw string index signature would widen to `string | number`, but `Record` does not."
```

```mistakes
- **Expecting `keyof { [k: string]: V }` to be `string`.** It is `string | number`, because a numeric key is coerced to a string at runtime and TypeScript admits it.
- **Thinking named keys survive an index signature.** `keyof { id: number; [k: string]: V }` is `string | number`, not `"id"`. The index signature swallows the specific keys.
- **Treating `Record<string, V>` and `{ [k: string]: V }` as identical.** Their `keyof` differs: `string` for `Record`, `string | number` for the index signature. `Record` is a mapped type.
- **Reaching for an index signature when you want fixed keys.** An index signature means "any key." For a known set, use a plain object type or `Record<"a" | "b", V>` so `keyof` lists them.
```

## Practice

```task
id: sig-reveal
title: Reveal the keys of a string index signature
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `dict.ts` with a single line `const k: keyof { [word: string]: number } = true`, deliberately assigning a `boolean` so the compiler prints the key type.

  Run `tsc --noEmit dict.ts` and confirm the key type is `string | number`, not `string`:

  ```
  dict.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'Write the index signature inline so the compiler expands its `keyof`.'
  - 'Assigning a `boolean` forces the compiler to print the expected key type.'
  - 'The point is the `| number` you did not write.'
checks:
  - name: The string index keyof includes number
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit dict.ts 2>&1 | grep -q "type 'string | number'" && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > dict.ts <<'EOF'
  const k: keyof { [word: string]: number } = true
  EOF
  tsc --noEmit dict.ts
```

```task
id: sig-record-keys
title: Keep exact keys with Record
goal: |
  Still in `~/lab/keyof-and-indexed-access`, write `roles.ts` with `const r: keyof Record<"admin" | "guest", number> = "owner"`, using a key the record does not define.

  Run `tsc --noEmit roles.ts` and confirm `keyof` is the exact literal union you passed to `Record`, proving it did not widen to `string | number`:

  ```
  roles.ts(1,7): error TS2322: Type '"owner"' is not assignable to type '"admin" | "guest"'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - '`keyof Record<K, V>` is `K` exactly.'
  - 'Here `K` is `"admin" | "guest"`, so `"owner"` is rejected.'
  - 'Contrast this with a raw string index signature, which would widen.'
checks:
  - name: Record keyof is the exact key union
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit roles.ts 2>&1 | grep -q 'type .*"admin" | "guest"' && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > roles.ts <<'EOF'
  const r: keyof Record<"admin" | "guest", number> = "owner"
  EOF
  tsc --noEmit roles.ts
```
