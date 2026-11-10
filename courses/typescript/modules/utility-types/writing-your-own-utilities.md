---
id: writing-your-own-utilities
title: "Writing your own utilities"
summary: "The standard utilities are not magic — each is a short mapped or conditional type you can read in `lib.es5.d.ts`, and the same tools build utilities the standard library does not ship. This lesson writes three: `Mutable<T>` strips `readonly` with the `-readonly` modifier, the mirror of the `+readonly` that `Readonly` adds; `PartialBy<T, K>` makes only chosen keys optional by composing `Omit`, `Pick` and `Partial`; and `DeepReadonly<T>` freezes a nested object by recursing through a conditional type. Each is read from a declaration file and proven with a deliberate error, so you see exactly what the utility produced rather than its unexpanded name."
minutes: 30
objectives:
  - "Strip a modifier with `-readonly` and `-?` in a mapped type"
  - "Compose `Omit`, `Pick` and `Partial` into a `PartialBy<T, K>` utility"
  - "Recurse a mapped type through a conditional to reach nested properties"
  - "Prove a custom utility's result with an error probe"
  - "Decide when a named utility is worth more than an inline type"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
resources:
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "Read the real definitions. `Readonly`, `Partial`, `Pick`, `Omit`, `Exclude` and the rest are a few lines each — nothing you cannot write yourself once you know mapped and conditional types."
  - title: "type-fest"
    url: https://github.com/sindresorhus/type-fest
    kind: reference
    note: "A library of ready-made utilities, including `PartialDeep`, `ReadonlyDeep`, `SetOptional` and `Merge`. Worth reaching for before hand-rolling a complex one — but read a couple of its definitions to see the same techniques at a larger scale."
---

## The utilities are just types you can write

Every utility in this module is a short definition you could have written. `Readonly<T>` adds `readonly` to each property; its opposite — remove `readonly` — is not in the standard library, but you write it with the subtracting modifier `-readonly` from [[mapped-types]]. The pattern is a mapped type where you *subtract* the modifier instead of adding it:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > mutable.ts <<'EOF'
type Frozen = { readonly id: number; readonly name: string }
type Mutable<T> = { -readonly [K in keyof T]: T[K] }
type Thawed = Mutable<Frozen>
declare const t: Thawed
EOF

$ tsc --declaration --emitDeclarationOnly mutable.ts

$ cat mutable.d.ts
type Frozen = {
    readonly id: number;
    readonly name: string;
};
type Mutable<T> = {
    -readonly [K in keyof T]: T[K];
};
type Thawed = Mutable<Frozen>;
declare const t: Thawed;
```

The `-readonly` says "take the `readonly` off every key you copy." (The matching `-?` removes optionality — that is exactly how `Required` from earlier in this module is built.) To prove it works, first confirm the original is genuinely read-only:

```console runnable
$ cat > frozen.ts <<'EOF'
type Frozen = { readonly id: number; readonly name: string }
const f: Frozen = { id: 1, name: "Ada" }
f.id = 2
EOF

$ tsc --noEmit frozen.ts
frozen.ts(3,3): error TS2540: Cannot assign to 'id' because it is a read-only property.
```

Now run the same assignment through `Mutable`. The `readonly` is gone, so the write is allowed and the program runs:

```console runnable
$ cat > thaw.ts <<'EOF'
type Frozen = { readonly id: number; readonly label: string }
type Mutable<T> = { -readonly [K in keyof T]: T[K] }
const m: Mutable<Frozen> = { id: 1, label: "draft" }
m.id = 2
console.log(m.id, m.label)
EOF

$ node thaw.ts
2 draft
```

`m.id = 2` was an error on `Frozen` and is fine on `Mutable<Frozen>` — the modifier was stripped. That is the whole utility: one line, doing the exact opposite of `Readonly`.

```quiz
id: ut-minus-readonly
question: "What does the `-` in `{ -readonly [K in keyof T]: T[K] }` do?"
options:
  - text: "Removes the `readonly` modifier from each property as it is mapped"
    correct: true
  - "Marks each property as private"
  - "Deletes properties from the type"
  - "Negates the property's value type"
explain: "In a mapped type, `+` adds a modifier and `-` removes one. `-readonly` strips `readonly`; `-?` strips optionality. It is how you write the inverse of `Readonly` or `Required`."
```

## Composing existing utilities

You rarely start from scratch. The most useful custom utilities snap the standard ones together. A common need: make *some* keys optional while the rest stay required — `Partial` makes them all optional, which is too blunt. Build `PartialBy<T, K>` by keeping the untouched keys with `Omit`, making the chosen keys optional with `Partial<Pick<...>>`, and intersecting the two:

```console runnable
$ cat > partialby.ts <<'EOF'
type User = { id: number; name: string; email: string }
type PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>
type Draft = PartialBy<User, "email">
declare const d: Draft
EOF

$ tsc --declaration --emitDeclarationOnly partialby.ts

$ cat partialby.d.ts
type User = {
    id: number;
    name: string;
    email: string;
};
type PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>;
type Draft = PartialBy<User, "email">;
declare const d: Draft;
```

Read the definition left to right: `Omit<T, K>` is everything except the chosen keys (here `{ id, name }`, both required), and `Partial<Pick<T, K>>` is the chosen keys made optional (here `{ email?: string }`). The `&` glues them into one object type. The `K extends keyof T` constraint — from [[keyof-and-indexed-access]] — is what makes `PartialBy<User, "passwrd">` a compile error instead of a silent no-op. Prove that only `email` became optional by assigning an empty object:

```console runnable
$ cat > draft.ts <<'EOF'
type User = { id: number; name: string; email: string }
type PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>
type Draft = PartialBy<User, "email">
const bad: Draft = {}
EOF

$ tsc --noEmit draft.ts
draft.ts(4,7): error TS2322: Type '{}' is not assignable to type 'Draft'.
  Type '{}' is missing the following properties from type 'Omit<User, "email">': id, name
```

The error names `id` and `name` as missing but says nothing about `email` — because `email` is now optional and an empty object satisfies it. That is the proof the utility did its one job. A value with the required keys and no `email` is accepted and runs:

```console runnable
$ cat > signup.ts <<'EOF'
type User = { id: number; name: string; email: string }
type PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>
type Draft = PartialBy<User, "email">
const d: Draft = { id: 1, name: "Ada" }
console.log(d.name, d.email ?? "no email")
EOF

$ node signup.ts
Ada no email
```

## Recursing for depth

`Readonly` is shallow — it freezes the top level but not a nested object. To freeze all the way down, combine a mapped type with a conditional from [[conditional-types]]: for each property, if its value is an object, recurse; otherwise keep it as is.

```console runnable
$ cat > deep.ts <<'EOF'
type DeepReadonly<T> = {
  readonly [K in keyof T]: T[K] extends object ? DeepReadonly<T[K]> : T[K]
}
type Config = { name: string; db: { host: string; port: number } }
type Locked = DeepReadonly<Config>
declare const c: Locked
EOF

$ tsc --declaration --emitDeclarationOnly deep.ts

$ cat deep.d.ts
type DeepReadonly<T> = {
    readonly [K in keyof T]: T[K] extends object ? DeepReadonly<T[K]> : T[K];
};
type Config = {
    name: string;
    db: {
        host: string;
        port: number;
    };
};
type Locked = DeepReadonly<Config>;
declare const c: Locked;
```

The utility refers to itself — `DeepReadonly<T[K]>` inside its own body — which is allowed and is how the freeze reaches every level. Shallow `Readonly<Config>` would stop `config.name = "x"` but still allow `config.db.port = 5`. `DeepReadonly` catches the nested write too:

```console runnable
$ cat > freeze.ts <<'EOF'
type DeepReadonly<T> = {
  readonly [K in keyof T]: T[K] extends object ? DeepReadonly<T[K]> : T[K]
}
type Config = { name: string; db: { host: string; port: number } }
type Locked = DeepReadonly<Config>
const c: Locked = { name: "app", db: { host: "localhost", port: 5432 } }
c.db.port = 5
EOF

$ tsc --noEmit freeze.ts
freeze.ts(7,6): error TS2540: Cannot assign to 'port' because it is a read-only property.
```

`c.db.port` is two levels deep, and it is read-only — the recursion carried the modifier down into `db`. This version treats arrays and functions as objects too (they satisfy `T[K] extends object`), which is usually fine but worth knowing; a production-grade `ReadonlyDeep` handles those cases specially, which is a good reason to reach for a library like `type-fest` once a utility grows past a few lines.

```quiz
id: ut-deep-recursion
question: "In `DeepReadonly<T>`, why does the body refer to `DeepReadonly<T[K]>`?"
options:
  - text: "So an object-valued property is frozen recursively, not just the top level"
    correct: true
  - "To make the type compile faster"
  - "Because mapped types require a self-reference"
  - "It is a mistake; it would cause infinite recursion"
explain: "The conditional checks whether a property is an object and, if so, applies `DeepReadonly` to it. That self-reference is what makes the freeze reach nested levels instead of stopping at the top."
```

```mistakes
- **Reaching for `Partial` when you mean some keys.** `Partial<T>` makes *every* property optional. When only a few should be, compose `Omit<T, K> & Partial<Pick<T, K>>` so the rest stay required.
- **Dropping the `K extends keyof T` constraint.** Without it, a typo in the key list is accepted silently. The constraint turns `PartialBy<User, "emial">` into a compile error, which is the whole point of a typed utility.
- **Expecting `Readonly` to be deep.** It freezes one level. A nested object stays writable unless you recurse with a `DeepReadonly`.
- **Forgetting `extends object` catches arrays and functions.** They are objects, so a naive `DeepReadonly` recurses into them too. For simple nested config that is fine; for anything richer, use a vetted library utility.
- **Writing a utility you only use once.** A named utility earns its keep when it is reused or when the name explains intent. For a one-off, an inline `Omit<User, "email"> & { email?: string }` is clearer than a new type alias.
```

## Practice

```task
id: ut-own-partialby
title: Write a PartialBy utility
goal: |
  Work in `~/lab/utility-types`. Write `product.ts` with a `type Product = { sku: string; title: string; discount: number }`, a `type PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>`, and a `type NewProduct = PartialBy<Product, "discount">`. Make a `const p: NewProduct = { sku: "A1", title: "Widget" }` (no `discount`), and print `p.sku` and `p.discount ?? 0`.

  `discount` must be optional while `sku` and `title` stay required. It must type-check cleanly under strict, and running it must print exactly:

  ```
  A1 0
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The utility is `Omit<T, K> & Partial<Pick<T, K>>`.'
  - 'Constrain the key with `K extends keyof T`.'
  - 'Read the missing field with `p.discount ?? 0`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict product.ts && echo clean
    expect: clean
  - name: It composes Omit, Partial and Pick
    run: cd /home/learner/lab/utility-types && grep -qF 'Omit<T, K> & Partial<Pick<T, K>>' product.ts && echo ok
    expect: ok
  - name: Running it prints the sku and defaulted discount
    run: cd /home/learner/lab/utility-types && node product.ts
    expect: A1 0
solution: |
  cd ~/lab/utility-types
  cat > product.ts <<'EOF'
  type Product = { sku: string; title: string; discount: number }
  type PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>
  type NewProduct = PartialBy<Product, "discount">
  const p: NewProduct = { sku: "A1", title: "Widget" }
  console.log(p.sku, p.discount ?? 0)
  EOF
  tsc --noEmit --strict product.ts
  node product.ts
```

```task
id: ut-own-mutable
title: Write a Mutable utility
goal: |
  Still in `~/lab/utility-types`, write `settings.ts` with a `type Settings = { readonly theme: string; readonly volume: number }`, a `type Mutable<T> = { -readonly [K in keyof T]: T[K] }`, and a `const s: Mutable<Settings> = { theme: "dark", volume: 5 }`. Reassign `s.volume = 10`, then print `s.theme` and `s.volume`.

  The reassignment must be allowed, which proves the `readonly` was stripped. It must type-check cleanly under strict, and running it must print exactly:

  ```
  dark 10
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The subtracting modifier is `-readonly`.'
  - 'Map every key: `{ -readonly [K in keyof T]: T[K] }`.'
  - 'Assigning `s.volume` would be an error on `Settings` but is fine on `Mutable<Settings>`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict settings.ts && echo clean
    expect: clean
  - name: It strips readonly with the minus modifier
    run: cd /home/learner/lab/utility-types && grep -qF '-readonly [K in keyof T]' settings.ts && echo ok
    expect: ok
  - name: Running it prints the mutated settings
    run: cd /home/learner/lab/utility-types && node settings.ts
    expect: dark 10
solution: |
  cd ~/lab/utility-types
  cat > settings.ts <<'EOF'
  type Settings = { readonly theme: string; readonly volume: number }
  type Mutable<T> = { -readonly [K in keyof T]: T[K] }
  const s: Mutable<Settings> = { theme: "dark", volume: 5 }
  s.volume = 10
  console.log(s.theme, s.volume)
  EOF
  tsc --noEmit --strict settings.ts
  node settings.ts
```
