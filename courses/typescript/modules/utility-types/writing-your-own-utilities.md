---
id: writing-your-own-utilities
title: "Writing your own utilities"
summary: "Each standard utility is a short mapped or conditional type that you can read in `lib.es5.d.ts`, and the same tools build utilities that the standard library does not include. This lesson writes three. `Mutable<T>` removes `readonly` with the `-readonly` modifier, the opposite of the `readonly` that `Readonly` adds. `PartialBy<T, K>` makes only the chosen keys optional by combining `Omit`, `Pick` and `Partial`. `DeepReadonly<T>` makes a nested object read-only at every level, with a mapped type that applies itself again through a conditional type. Each result is checked with a deliberate error or a run, so you see what the utility produced and not only its name. The lesson also fixes a first version of `DeepReadonly` that makes function properties impossible to call."
minutes: 30
objectives:
  - "Remove a modifier with `-readonly` or `-?` in a mapped type"
  - "Combine `Omit`, `Pick` and `Partial` into a `PartialBy<T, K>` utility"
  - "Write a recursive mapped type that reaches nested properties and keeps function types callable"
  - "Check a custom utility's result with a deliberate error"
  - "Decide when a named utility is worth more than an inline type"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
resources:
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The standard library file with the real definitions. `Readonly`, `Partial`, `Pick`, `Omit`, `Exclude` and the rest are a few lines each, written with the same mapped and conditional types that you use in this lesson."
  - title: "type-fest"
    url: https://github.com/sindresorhus/type-fest
    kind: reference
    note: "A library of ready-made utilities, including `PartialDeep`, `ReadonlyDeep`, `SetOptional` and `Merge`. Check it before you write a complex utility yourself, and read a few of its definitions to see the same techniques at a larger scale."
---

## The utilities are types you can write

Every utility in this module is a short definition that you could write yourself. `Readonly<T>` adds `readonly` to each property. The standard library has no utility that does the opposite, but you can write one with the `-readonly` modifier from [[mapped-types]], in a mapped type that removes the modifier instead of adding it:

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

The declaration file prints `Thawed` by its alias, so it does not show the result. The `-readonly` modifier removes `readonly` from every property that the mapped type copies. The matching `-?` removes the optional marker, and that is how `Required` from the partial-required-readonly lesson is defined. To see the effect, first confirm that the original type is read-only:

```console runnable
$ cat > frozen.ts <<'EOF'
type Frozen = { readonly id: number; readonly name: string }
const f: Frozen = { id: 1, name: "Ada" }
f.id = 2
EOF

$ tsc --noEmit frozen.ts
frozen.ts(3,3): error TS2540: Cannot assign to 'id' because it is a read-only property.
```

The position `(3,3)` points at `id` in `f.id = 2`. Now make the same assignment through `Mutable`. The `readonly` is gone, so the assignment is allowed, and the program runs:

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

`m.id = 2` is an error on `Frozen`, but it compiles on `Mutable<Frozen>`, because the modifier was removed. The program prints the new `id` and the unchanged `label`. The whole utility is one line that does the opposite of `Readonly`.

```quiz
id: ut-minus-readonly
question: "What does the `-` in `{ -readonly [K in keyof T]: T[K] }` do?"
options:
  - text: "It removes the `readonly` modifier from each property that the mapped type copies"
    correct: true
  - "It marks each property as private, so code outside the type cannot read it"
  - "It deletes the `readonly` properties, so only the writable ones remain"
  - "It negates the value type, so each property accepts any type except `T[K]`"
explain: "In a mapped type, `+` adds a modifier and `-` removes one. `-readonly` removes `readonly`, and `-?` removes the optional marker. With `-readonly`, you can write the opposite of `Readonly`, and `Required` uses `-?` to undo what `Partial` adds."
```

## Composing existing utilities

Many useful utilities are built from the standard ones. A common need is to make some keys optional while the rest stay required. `Partial` makes every key optional, which is too much. Build `PartialBy<T, K>` from two parts. `Omit<T, K>` keeps the other keys as they are, and `Partial<Pick<T, K>>` makes the chosen keys optional. An intersection joins the two:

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

Read the definition from left to right. `Omit<T, K>` is every key except the chosen ones, here `id` and `name`, which stay required. `Partial<Pick<T, K>>` is the chosen keys made optional, here `email?: string`. The `&` joins them into one object type. The constraint `K extends keyof T` from [[keyof-and-indexed-access]] makes a misspelled key such as `PartialBy<User, "emial">` a compile error. The declaration file prints `Draft` by its alias, so assign an empty object to see which keys are still required:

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

The first line says that `{}` is not assignable to `Draft`. The second line names the part of the intersection that fails, `Omit<User, "email">`, and lists `id` and `name` as missing. It says nothing about `email`, because `email` is now optional, so an empty object satisfies `Partial<Pick<User, "email">>`. A value with the required keys and no `email` is accepted, and it runs:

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

The object has no `email`, so `d.email` is `undefined`, and `??` prints the fallback `no email`. The type of `d.email` is `string | undefined`, so the compiler makes you handle the missing case. `const e: string = d.email` fails with `TS2322: Type 'string | undefined' is not assignable to type 'string'`.

## Recursing into nested objects

`Readonly` is shallow. It makes the top-level properties read-only, but the properties of a nested object stay writable. To make every level read-only, combine a mapped type with a conditional type from [[conditional-types]]. For each property, if the value is an object, apply the utility to that value again, and otherwise keep the value type as it is:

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

The utility refers to itself, with `DeepReadonly<T[K]>` inside its own body. A type alias may refer to itself inside an object or mapped type, and the recursion carries `readonly` to every level. The shallow `Readonly<Config>` rejects `c.name = "x"` but still allows `c.db.port = 5`. `DeepReadonly` rejects the nested assignment too:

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

`port` is two levels deep, and it is read-only, because the recursion carried the modifier into `db`. The position `(7,6)` points at `port` in `c.db.port = 5`.

```quiz
id: ut-deep-recursion
question: "In `DeepReadonly<T>`, why does the body refer to `DeepReadonly<T[K]>`?"
options:
  - text: "So that a property whose value is an object is made read-only too, not only the top level"
    correct: true
  - "To make the type check faster, because the compiler caches the inner result"
  - "Because every mapped type must refer to itself"
  - "It is a mistake, because a type that refers to itself recurses forever"
explain: "The conditional type checks whether a property's value is an object, and if it is, applies `DeepReadonly` to that value. The self-reference makes the utility reach nested levels instead of stopping at the top. The recursion stops at values such as `string` and `number`, which the conditional keeps as they are."
```

## Arrays and functions in a deep type

Arrays and functions are objects too, so they also satisfy `T[K] extends object`, and `DeepReadonly` recurses into them. Give it a type with an array and a function, and use both:

```console runnable
$ cat > fn.ts <<'EOF'
type DeepReadonly<T> = {
  readonly [K in keyof T]: T[K] extends object ? DeepReadonly<T[K]> : T[K]
}
type App = { tags: string[]; greet: () => string }
declare const app: DeepReadonly<App>
app.tags.push("x")
app.greet()
EOF

$ tsc --noEmit fn.ts
fn.ts(6,10): error TS2339: Property 'push' does not exist on type 'readonly string[]'.
fn.ts(7,5): error TS2349: This expression is not callable.
  Type 'DeepReadonly<() => string>' has no call signatures.
```

The first error, at `push` in position `(6,10)`, is the one you want. A mapped type over an array type produces an array type, so `tags` became `readonly string[]`, which has no `push` method. The second error is a bug in the utility. A mapped type over a function type copies only the function's properties, and a call signature is not a property, so `DeepReadonly<() => string>` has no call signature. The call fails at `greet`, position `(7,5)`, and the second line of the error names the mapped type.

Check for a function before the object case, and keep a function type as it is:

```console runnable
$ cat > fixed.ts <<'EOF'
type DeepReadonly<T> = {
  readonly [K in keyof T]: T[K] extends (...args: any[]) => any
    ? T[K]
    : T[K] extends object
      ? DeepReadonly<T[K]>
      : T[K]
}
type App = { tags: string[]; greet: () => string }
declare const app: DeepReadonly<App>
app.tags.push("x")
app.greet()
EOF

$ tsc --noEmit fixed.ts
fixed.ts(10,10): error TS2339: Property 'push' does not exist on type 'readonly string[]'.
```

Only the `push` error is left. `greet` keeps its type `() => string`, so `app.greet()` compiles, and `tags` is still a read-only array. Library versions, such as `ReadonlyDeep` in `type-fest`, also handle types such as `Map` and `Set`, which is a reason to use a tested library once a utility grows past a few lines.

```mistakes
- **Using `Partial` when only some keys should be optional.** `Partial<T>` makes every property optional. When only a few should be, combine `Omit<T, K> & Partial<Pick<T, K>>`, so the rest stay required.
- **Dropping the `K extends keyof T` constraint.** `Pick<T, K>` requires that `K` is a key of `T`, so without the constraint, the definition itself fails with `TS2344: Type 'K' does not satisfy the constraint 'keyof T'`. With the constraint, a misspelled key such as `PartialBy<User, "emial">` fails where you use the utility, with `TS2344: Type '"emial"' does not satisfy the constraint 'keyof User'`.
- **Expecting `Readonly` to be deep.** It makes only the top level read-only. A nested object stays writable unless you use a recursive utility such as `DeepReadonly`.
- **Forgetting that `extends object` also matches functions.** The first version of `DeepReadonly` recurses into a function type and removes its call signature, so a method can no longer be called. Check for a function first, as the fixed version does, or use a tested utility such as `ReadonlyDeep` from `type-fest`.
- **Writing a utility that you use only once.** A named utility is worth it when you reuse it or when its name explains the intent. For a single use, an inline `Omit<User, "email"> & { email?: string }` is clearer than a new type alias.
```

## Practice

```task
id: ut-own-partialby
title: Write a PartialBy utility
goal: |
  Work in `~/lab/utility-types`. Write `product.ts` with a type `Product = { sku: string; title: string; discount: number }`, a type `PartialBy<T, K extends keyof T> = Omit<T, K> & Partial<Pick<T, K>>`, a type `NewProduct = PartialBy<Product, "discount">` and a constant `const p: NewProduct = { sku: "A1", title: "Widget" }` with no `discount`. Print `p.sku` and `p.discount ?? 0`.

  `discount` is optional, and `sku` and `title` stay required. The file must type-check under `strict`, and the output must be exactly:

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
  Still in `~/lab/utility-types`, write `settings.ts` with a type `Settings = { readonly theme: string; readonly volume: number }`, a type `Mutable<T> = { -readonly [K in keyof T]: T[K] }` and a constant `const s: Mutable<Settings> = { theme: "dark", volume: 5 }`. Assign `s.volume = 10`, and then print `s.theme` and `s.volume`.

  The assignment compiles only because `Mutable` removed `readonly`. The file must type-check under `strict`, and the output must be exactly:

  ```
  dark 10
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The modifier that removes `readonly` is `-readonly`.'
  - 'Map every key, as in `{ -readonly [K in keyof T]: T[K] }`.'
  - 'Assigning `s.volume` is an error on `Settings`, but it compiles on `Mutable<Settings>`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict settings.ts && echo clean
    expect: clean
  - name: It strips readonly with the minus modifier
    run: cd /home/learner/lab/utility-types && grep -qF -e '-readonly [K in keyof T]' settings.ts && echo ok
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
