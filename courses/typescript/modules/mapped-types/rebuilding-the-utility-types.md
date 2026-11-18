---
id: rebuilding-the-utility-types
title: "Rebuilding the utility types"
summary: "The standard library's `Partial`, `Readonly` and `Pick` are not built into the compiler. Each is a one-line mapped type that you can now write yourself. `Partial<T>` adds `?` to every member, `Readonly<T>` adds `readonly`, and `Pick<T, K>` maps over a chosen subset of keys with a `K extends keyof T` constraint. This lesson rebuilds all three, assigns between a rebuilt `Partial` and the real one to show they are interchangeable and shows the constraint on `Pick` rejecting a key the type does not have."
minutes: 25
objectives:
  - "Rebuild `Partial<T>` as a mapped type that adds `?`"
  - "Rebuild `Readonly<T>` as a mapped type that adds `readonly`"
  - "Rebuild `Pick<T, K>` with a `K extends keyof T` constraint"
  - "Show that a hand-built utility is interchangeable with the library's"
  - "See the constraint reject a key outside `keyof T`"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The real definitions of `Partial`, `Required`, `Readonly`, `Pick` and `Record` are in this file, each a one-line mapped type like the ones this lesson writes. A look at them shows that they are ordinary type declarations."
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: docs
    note: "`Pick<T, K extends keyof T>` uses `keyof` for its constraint. [[keyof-and-indexed-access]] explains why `K` must extend `keyof T`."
---

## Three utility types, three mapped types

`Partial`, `Readonly` and `Pick` are mapped types that you can now write yourself. `Partial<T>` adds the `?` modifier, `Readonly<T>` adds `readonly`, and `Pick<T, K>` maps over a subset of keys. Write all three and emit them:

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

Each is one line. `MyPartial` loops and adds `?`, and `MyReadonly` loops and adds `readonly`. `MyPick` loops over `K`, a subset of keys constrained to `keyof T` so that you cannot pick a key that is not there, and copies each value with `T[P]`. Apart from the name of the loop variable, these are the definitions in the standard library.

```quiz
id: mt-rebuild-pick
question: "Why does `Pick<T, K>` constrain `K extends keyof T`?"
options:
  - text: "So you can pick only keys the type has, and a key outside `keyof T` is rejected"
    correct: true
  - "To make `Pick` run faster"
  - "Because mapped types require a constraint on every parameter"
  - "To rename the picked keys"
explain: "The constraint `K extends keyof T` ties the chosen keys to the type's real keys. Pick a key the type does not have and the constraint fails at compile time, before the map runs."
```

## The rebuilt type is interchangeable

A rebuilt utility does more than resemble the library's. It resolves to the same shape, so the two are assignable in both directions. Assign a library `Partial<User>` to your `MyPartial<User>` and back again, with no error:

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

Both assignments type-check. `MyPartial<User>` and `Partial<User>` resolve to the same shape, `{ id?: number; name?: string }`, and under structural typing that makes them interchangeable. Your hand-built version can replace the real one anywhere.

## The constraint catches a bad key

The `K extends keyof T` constraint on `MyPick` rejects a key the type does not have, at the point where you name it:

```console runnable
$ cat > pickbad.ts <<'EOF'
type MyPick<T, K extends keyof T> = { [P in K]: T[P] }
type User = { id: number; name: string }
type Bad = MyPick<User, "email">
EOF

$ tsc --noEmit pickbad.ts
pickbad.ts(3,25): error TS2344: Type '"email"' does not satisfy the constraint 'keyof User'.
```

`"email"` is not a key of `User`, so it does not satisfy `keyof User`, and the compiler stops you with `TS2344` before the map runs. This is why `Pick` never produces a member the source type lacks: the constraint guarantees that every picked key exists. Not every utility type is a mapped type, though. `Exclude` and `ReturnType`, for example, are conditional types, which [[conditional-types]] covers.

```mistakes
- **Writing `Pick` without the constraint.** `type MyPick<T, K> = { [P in K]: T[P] }` fails, because `T[P]` is valid only when `P` is a key of `T`. The compiler reports `TS2536` on `T[P]`, and `TS2322` because an unconstrained `K` may not be a valid key type. The `K extends keyof T` constraint is what makes `T[P]` legal.
- **Thinking a rebuilt utility is a different type.** Under structural typing, `MyPartial<T>` and `Partial<T>` are interchangeable when they resolve to the same shape. Your version is the same type, written a second time.
- **Using a hand-built utility in real code.** Use the built-in `Partial`, `Readonly`, `Pick`, `Record` and `Required`, which every TypeScript reader recognizes. Rebuild them to learn, not to ship.
- **Expecting `Pick` to reach nested members.** `Pick<T, K>` selects top-level keys only. It has no path syntax, so to reach nested members you combine `Pick` with indexed access or another mapped type.
```

## Practice

```task
id: mt-rebuild-required
title: Rebuild Required from scratch
goal: |
  Work in `~/lab/mapped-types`. Write `required.ts` with a mapped type `MyRequired<T> = { [K in keyof T]-?: T[K] }` that strips the optional modifier, and apply it to `type Draft = { title?: string; body?: string }`. Then build a `const post: MyRequired<Draft>`, which must now supply both keys, and print `post.title`.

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
  Still in `~/lab/mapped-types`, write `pick.ts` with `MyPick<T, K extends keyof T> = { [P in K]: T[P] }`, a `type User = { id: number; name: string; secret: string }`, a derived `type Public = MyPick<User, "id" | "name">` and a `const u: Public = { id: 1, name: "Ada" }`. Then print `u.name`.

  The derived type must have only `id` and `name`, so supplying `secret` would be an error. The file must type-check cleanly under strict, and running it must print exactly:

  ```
  Ada
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The constraint `K extends keyof T` makes `T[P]` valid.'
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
