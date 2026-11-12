---
id: rebuilding-the-utility-types
title: "Rebuilding the utility types"
summary: "The standard library's `Partial`, `Readonly` and `Pick` are not compiler magic — each is a one-line mapped type, and now you can write them. `Partial<T>` adds `?` to every member, `Readonly<T>` adds `readonly`, and `Pick<T, K>` maps over a chosen subset of keys with a `K extends keyof T` constraint. This lesson rebuilds all three from scratch, proves each is interchangeable with the real one by assigning across them, and shows the constraint on `Pick` rejecting a key the type does not have. Reading these as plain mapped types takes the mystery out of every utility type you will meet."
minutes: 25
objectives:
  - "Rebuild `Partial<T>` as a mapped type that adds `?`"
  - "Rebuild `Readonly<T>` as a mapped type that adds `readonly`"
  - "Rebuild `Pick<T, K>` with a `K extends keyof T` constraint"
  - "Prove a hand-built utility is interchangeable with the library's"
  - "See the constraint reject a key outside `keyof T`"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "The real definitions of `Partial`, `Required`, `Readonly`, `Pick` and `Record` live here, and they are exactly the mapped types this lesson rebuilds. Worth one look to see there is no magic."
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: docs
    note: "`Pick<T, K extends keyof T>` leans on `keyof` for its constraint. The module [[keyof-and-indexed-access]] is the background for why `K` must extend `keyof T`."
---

## Three utility types, three mapped types

Everything in this module has been building toward a plain truth: the utility types are mapped types you could have written. `Partial<T>` adds the `?` modifier, `Readonly<T>` adds `readonly`, and `Pick<T, K>` maps over a subset of keys. Write all three and emit them:

```console runnable
$ mkdir -p ~/lab/mapped-types

$ cd ~/lab/mapped-types

$ cat > rebuild.ts <<'EOF'
type MyPartial<T> = { [K in keyof T]?: T[K] }
type MyReadonly<T> = { readonly [K in keyof T]: T[K] }
type MyPick<T, K extends keyof T> = { [P in K]: T[P] }

type User = { id: number; name: string; admin: boolean }

type P = MyPartial<User>
type R = MyReadonly<User>
type Named = MyPick<User, "id" | "name">
declare const p: P
declare const r: R
declare const named: Named
EOF

$ tsc --declaration --emitDeclarationOnly rebuild.ts

$ cat rebuild.d.ts
type MyPartial<T> = {
    [K in keyof T]?: T[K];
};
type MyReadonly<T> = {
    readonly [K in keyof T]: T[K];
};
type MyPick<T, K extends keyof T> = {
    [P in K]: T[P];
};
type User = {
    id: number;
    name: string;
    admin: boolean;
};
type P = MyPartial<User>;
type R = MyReadonly<User>;
type Named = MyPick<User, "id" | "name">;
declare const p: P;
declare const r: R;
declare const named: Named;
```

Each is one line. `MyPartial` loops and adds `?`; `MyReadonly` loops and adds `readonly`; `MyPick` loops over `K` — a subset of keys, constrained to `keyof T` so you cannot pick a key that is not there — and copies each value with `T[P]`. These are, member for member, the definitions in the standard library.

```quiz
id: mt-rebuild-pick
question: "Why does `Pick<T, K>` constrain `K extends keyof T`?"
options:
  - text: "So you can only pick keys the type actually has; a key outside `keyof T` is rejected"
    correct: true
  - "To make `Pick` run faster"
  - "Because mapped types require a constraint on every parameter"
  - "To rename the picked keys"
explain: "The constraint `K extends keyof T` ties the chosen keys to the type's real keys. Pick a key the type does not have and the constraint fails at compile time, before the map runs."
```

## Proving they are interchangeable

A rebuilt utility is not just similar to the library's — it is the same type, so the two are mutually assignable. Assign a library `Partial<User>` into your `MyPartial<User>` and back again, with no error:

```console runnable
$ cat > equiv.ts <<'EOF'
type MyPartial<T> = { [K in keyof T]?: T[K] }
type User = { id: number; name: string }

const lib: Partial<User> = { id: 1 }
const mine: MyPartial<User> = lib
const back: Partial<User> = mine
EOF

$ tsc --noEmit --strict equiv.ts

$ echo "exit $?"
exit 0
```

Both assignments type-check. `MyPartial<User>` and `Partial<User>` resolve to the identical shape `{ id?: number; name?: string }`, so the compiler treats them as the same type — structural typing at work. Your hand-built version is a drop-in for the real one.

## The constraint catches a bad key

The `K extends keyof T` constraint on `MyPick` is not decoration — it rejects a key the type does not have, at the point you name it:

```console runnable
$ cat > pickbad.ts <<'EOF'
type MyPick<T, K extends keyof T> = { [P in K]: T[P] }
type User = { id: number; name: string }
type Bad = MyPick<User, "email">
EOF

$ tsc --noEmit pickbad.ts
pickbad.ts(3,25): error TS2344: Type '"email"' does not satisfy the constraint 'keyof User'.
```

`"email"` is not a key of `User`, so it does not satisfy `keyof User`, and the compiler stops you with `TS2344` before the map ever runs. This is why `Pick` never produces a garbage member: the constraint guarantees every picked key exists. You have now read, and rebuilt, the machinery behind the whole utility-types table.

```mistakes
- **Writing `Pick` without the constraint.** `type MyPick<T, K> = { [P in K]: T[P] }` fails, because `T[P]` is only valid when `P` is a key of `T`. The `K extends keyof T` constraint is what makes `T[P]` legal.
- **Thinking a rebuilt utility is a different type.** Structural typing means `MyPartial<T>` and `Partial<T>` are interchangeable when they resolve to the same shape. You are not making a copy; you are writing the same type.
- **Reaching for a hand-built utility in real code.** Now that you understand them, use the built-in `Partial`, `Readonly`, `Pick`, `Record` and `Required` — they are tested and recognized. Rebuild them to learn, not to ship.
- **Expecting `Pick` to deep-pick.** `Pick<T, K>` selects top-level keys only. There is no path syntax; to reach nested members you compose `Pick` with indexed access or another mapped type.
```

## Practice

```task
id: mt-rebuild-required
title: Rebuild Required from scratch
goal: |
  Work in `~/lab/mapped-types`. Write `required.ts` with a mapped type `MyRequired<T> = { [K in keyof T]-?: T[K] }` that strips the optional modifier, apply it to `type Draft = { title?: string; body?: string }`, and build a `const post: MyRequired<Draft>` that must now supply both keys. Print `post.title`.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  Hello
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The `-?` modifier removes the optional marker, making every member required.'
  - 'Both `title` and `body` must be supplied now.'
  - 'Build `{ title: "Hello", body: "..." }` and print `post.title`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict required.ts && echo clean
    expect: clean
  - name: It strips the optional modifier
    run: cd /home/learner/lab/mapped-types && grep -q ']-?' required.ts && echo ok
    expect: ok
  - name: Running it prints the required title
    run: cd /home/learner/lab/mapped-types && node required.ts
    expect: Hello
solution: |
  cd ~/lab/mapped-types
  cat > required.ts <<'EOF'
  type MyRequired<T> = { [K in keyof T]-?: T[K] }
  type Draft = { title?: string; body?: string }
  const post: MyRequired<Draft> = { title: "Hello", body: "world" }
  console.log(post.title)
  EOF
  tsc --noEmit --strict required.ts
  node required.ts
```

```task
id: mt-rebuild-pick-use
title: Rebuild Pick and use it
goal: |
  Still in `~/lab/mapped-types`, write `pick.ts` with `MyPick<T, K extends keyof T> = { [P in K]: T[P] }`, a `type User = { id: number; name: string; secret: string }`, a derived `type Public = MyPick<User, "id" | "name">`, and a `const u: Public = { id: 1, name: "Ada" }`. Print `u.name`.

  The derived type must have only `id` and `name` (supplying `secret` would be an error). It must type-check cleanly under strict, and running it must print exactly:

  ```
  Ada
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The constraint `K extends keyof T` lets `T[P]` be valid.'
  - '`MyPick<User, "id" | "name">` keeps only those two keys.'
  - 'A value with a `secret` key would be rejected.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict pick.ts && echo clean
    expect: clean
  - name: It constrains the key parameter to keyof T
    run: cd /home/learner/lab/mapped-types && grep -q 'extends keyof' pick.ts && echo ok
    expect: ok
  - name: Running it prints the picked name
    run: cd /home/learner/lab/mapped-types && node pick.ts
    expect: Ada
solution: |
  cd ~/lab/mapped-types
  cat > pick.ts <<'EOF'
  type MyPick<T, K extends keyof T> = { [P in K]: T[P] }
  type User = { id: number; name: string; secret: string }
  type Public = MyPick<User, "id" | "name">
  const u: Public = { id: 1, name: "Ada" }
  console.log(u.name)
  EOF
  tsc --noEmit --strict pick.ts
  node pick.ts
```
