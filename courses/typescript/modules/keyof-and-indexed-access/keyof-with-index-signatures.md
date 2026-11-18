---
id: keyof-with-index-signatures
title: "keyof with index signatures"
summary: "An index signature such as `{ [k: string]: number }` says that any string key maps to a number, yet `keyof` of it is not `string`. It is `string | number`, because JavaScript turns a numeric property key into a string, so a string-keyed object accepts numeric keys too. A number index signature gives `number`, and a symbol one gives `symbol`. This lesson reads `keyof` for each kind of index signature, explains where the `number` comes from and compares a raw index signature with the `Record` type, whose `keyof` is exactly the key type you gave it."
minutes: 22
objectives:
  - "Read `keyof` of a string, number and symbol index signature"
  - "Explain why a string index signature's `keyof` includes `number`"
  - "See an index signature absorb a type's declared keys"
  - "Contrast an index signature with `Record<K, V>`, whose `keyof` is `K`"
  - "Choose the shape that gives the key type you want"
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
    note: "`Record<K, V>` is a mapped type over `K`, which is why its `keyof` is `K` exactly and not `string | number`. [[mapped-types]] covers mapped types in full, and this lesson needs only this one consequence."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: docs
    note: "The runtime rule behind the extra `number`: a numeric property key is converted to a string, so `obj[0]` and `obj[\"0\"]` are the same property. That is why a string index signature accepts numeric keys."
---

## A string index gives string | number

An index signature describes an object whose keys are not fixed in advance. `{ [k: string]: number }` means any string key, each holding a number. You might expect `keyof` of that to be `string`, but it is `string | number`:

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

The `keyof` of a string index signature is `string | number`, of a number index signature `number` and of a symbol index signature `symbol`. The number and symbol cases are what you would expect, and the string case is the one to remember.

The reason is a runtime fact about JavaScript. Property keys are always strings or symbols, and a number used as a key is converted to a string. `obj[0]` and `obj["0"]` read the same property. So an object that accepts any string key also accepts any number key, and `keyof` reports both. The `number` in `string | number` matches what JavaScript allows.

```quiz
id: sig-string-keyof
question: "What is `keyof { [k: string]: boolean }`?"
options:
  - text: "`string | number`, because a string index also accepts numeric keys"
    correct: true
  - "`string`, because the key type is `string`"
  - "`boolean`, the value type"
  - "`never`, because no key is named"
explain: "A numeric key is converted to a string at runtime, so an object with a string index signature accepts numeric keys too. `keyof` reflects that and gives `string | number`."
```

## An index signature absorbs declared keys

Put named properties and a string index signature in the same type, and the index signature widens the key type. Every value must fit the index signature, and `keyof` becomes `string | number` instead of listing the named keys:

```console runnable
$ cat > mixed.ts <<'EOF'
const d: keyof { id: number; [k: string]: number } = true
EOF

$ tsc --noEmit mixed.ts
mixed.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
```

Even though `id` is named, `keyof` is `string | number` and not `"id" | string | number`, because the literal `"id"` is already a `string` and adds nothing to the union. An index signature means any key, and `keyof` cannot narrow that back to the few you wrote. If you want `keyof` to list specific keys, leave the index signature out.

## keyof of a Record is its key type

The `Record<K, V>` utility type looks like an index signature, but it is a mapped type over `K`, and its `keyof` is exactly `K`, with no extra `number`:

```console runnable
$ cat > record.ts <<'EOF'
const e: keyof Record<string, number> = true
const f: keyof Record<"x" | "y", number> = "z"
EOF

$ tsc --noEmit record.ts
record.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string'.
record.ts(2,7): error TS2322: Type '"z"' is not assignable to type '"x" | "y"'.
```

`keyof Record<string, number>` is `string`, with no `| number` this time, unlike the raw `{ [k: string]: number }` above. `keyof Record<"x" | "y", number>` is `"x" | "y"`, the exact literal keys you passed. The rule to remember is that `keyof Record<K, V>` is `K`. When you want to control the key type, use `Record`, and when you write a bare string index signature, expect the extra `number`.

```quiz
id: sig-record
question: "What is `keyof Record<\"a\" | \"b\", number>`?"
options:
  - text: "`\"a\" | \"b\"`, because the `keyof` of a `Record` is exactly the key type you gave it"
    correct: true
  - "`string | number`, as for a string index signature"
  - "`number`, the value type"
  - "`string`, because record keys are strings"
explain: "`Record<K, V>` is a mapped type over `K`, so `keyof Record<K, V>` is `K`. Here that is the literal union `\"a\" | \"b\"`. A raw string index signature would widen to `string | number`, but `Record` does not."
```

```mistakes
- **Expecting `keyof { [k: string]: V }` to be `string`.** It is `string | number`, because a numeric key is converted to a string at runtime and TypeScript allows it.
- **Thinking named keys survive an index signature.** `keyof { id: number; [k: string]: V }` is `string | number`, not `"id"`. The named keys disappear into the `string` of the index signature.
- **Treating `Record<string, V>` and `{ [k: string]: V }` as identical.** Their `keyof` differs, `string` for `Record` and `string | number` for the index signature, because `Record` is a mapped type.
- **Using an index signature when you want fixed keys.** An index signature means any key. For a known set, use a plain object type or `Record<"a" | "b", V>` so `keyof` lists them.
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

  Run `tsc --noEmit roles.ts` and confirm that `keyof` is the exact literal union you passed to `Record` and did not widen to `string | number`:

  ```
  roles.ts(1,7): error TS2322: Type '"owner"' is not assignable to type '"admin" | "guest"'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - '`keyof Record<K, V>` is `K` exactly.'
  - 'Here `K` is `"admin" | "guest"`, so `"owner"` is rejected.'
  - 'A raw string index signature would widen to `string | number` instead.'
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
