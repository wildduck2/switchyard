---
id: mapping-value-types
title: "Mapping value types"
summary: "A mapped type can transform each member's value as it loops, not just copy it. Because the loop binds both the key `K` and gives you `T[K]`, you can wrap every value in an array, widen it with `| null`, turn each into a function, or build any type expression you like out of `T[K]`. This is where mapped types stop being about modifiers and start deriving genuinely new shapes. This lesson builds a nullable version of a type and a boxed version, reads them from the declaration file, and proves the new value types with a strict-mode error."
minutes: 23
objectives:
  - "Transform each member's value using `T[K]` in the map"
  - "Widen every value with `T[K] | null`"
  - "Wrap every value in a container like `T[K][]`"
  - "Read the transformed value types from a declaration file"
  - "Confirm a transformed value type with a compiler error"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Union Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "Value transforms are written over a generic `T` so they apply to any input type. The module [[generics]] is the background for the `<T>` wrapping each of these helpers."
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "A common value transform turns each member into a function, as in a getter or an event-handler map. This chapter is the function-type syntax those transforms produce."
---

## The value part is an expression

In `{ [K in keyof T]: T[K] }`, the part after the colon is an ordinary type expression, and `T[K]` inside it is the original member's type. You are free to build something new out of it. Two of the most useful transforms: make every value nullable, and wrap every value in an array:

```console runnable
$ mkdir -p ~/lab/mapped-types

$ cd ~/lab/mapped-types

$ cat > transform.ts <<'EOF'
type User = { id: number; name: string }
type Nullable<T> = { [K in keyof T]: T[K] | null }
type Boxed<T> = { [K in keyof T]: T[K][] }
type NUser = Nullable<User>
type BUser = Boxed<User>
declare const n: NUser
declare const b: BUser
EOF

$ tsc --declaration --emitDeclarationOnly transform.ts

$ cat transform.d.ts
type User = {
    id: number;
    name: string;
};
type Nullable<T> = {
    [K in keyof T]: T[K] | null;
};
type Boxed<T> = {
    [K in keyof T]: T[K][];
};
type NUser = Nullable<User>;
type BUser = Boxed<User>;
```

`Nullable<User>` keeps the keys but makes each value `T[K] | null` — so `id` is `number | null` and `name` is `string | null`. `Boxed<User>` makes each value an array of the original — `id` is `number[]`, `name` is `string[]`. The key loop is unchanged; only the value expression differs.

```quiz
id: mt-value-expr
question: "In `{ [K in keyof T]: T[K][] }`, what is each value's type?"
options:
  - text: "An array of the original value type — `number` becomes `number[]`"
    correct: true
  - "The original value type, unchanged"
  - "`any[]`"
  - "A tuple of every value type in `T`"
explain: "`T[K]` is the original member's type, so `T[K][]` is an array of it. The value part of a mapped type is a normal type expression built from `T[K]`."
```

## Proving the transform with strict null checks

The declaration shows the shape; a strict-mode error shows the new value type is enforced. Under `--strict`, a `Nullable` member accepts `null` but still rejects `undefined`, because the transform added only `| null`:

```console runnable
$ cat > nullable.ts <<'EOF'
type User = { id: number; name: string }
type Nullable<T> = { [K in keyof T]: T[K] | null }
const n: Nullable<User> = { id: null, name: "Ada" }
const bad: Nullable<User> = { id: 1, name: undefined }
EOF

$ tsc --noEmit --strict nullable.ts
nullable.ts(4,38): error TS2322: Type 'undefined' is not assignable to type 'string | null'.
```

The first line is fine — `id: null` fits `number | null`. The second fails: `name` was transformed to `string | null`, and `undefined` is neither a `string` nor `null`. The error even prints the resolved value type, `string | null`, confirming the transform reached `name`. A value map derives a new type precisely, member by member.

```mistakes
- **Dropping `T[K]` and hard-coding a type.** `{ [K in keyof T]: string | null }` makes *every* value `string | null`, losing the original types. Keep `T[K]` in the expression — `T[K] | null` — to preserve each member's own type.
- **Confusing `T[K][]` with `T[][K]`.** `T[K][]` is an array of the member type. `T[]` is an array of the whole type; indexing it is something else entirely. Put the `[]` at the end of the member expression.
- **Expecting `| null` to also allow `undefined`.** Under strict, `null` and `undefined` are distinct. A `| null` transform does not admit `undefined`; add `| undefined` as well if you need both.
- **Transforming values but forgetting the keys stay the same.** A value map does not rename keys. If you need new names too, add an `as` clause alongside the value transform.
```

## Practice

```task
id: mt-value-promised
title: Wrap every value in a Promise
goal: |
  Work in `~/lab/mapped-types`. Write `promised.ts` with a mapped type `Promised<T> = { [K in keyof T]: Promise<T[K]> }`, apply it to `type Api = { count: number; label: string }`, and build a value where each member is a resolved promise (`Promise.resolve(...)`). Read `value.count` with `.then` and print the resolved number.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'Each value becomes `Promise<T[K]>`, so `count` is `Promise<number>`.'
  - 'Build `{ count: Promise.resolve(3), label: Promise.resolve("hi") }`.'
  - 'Read it with `value.count.then((c) => console.log(c))`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict promised.ts && echo clean
    expect: clean
  - name: It maps each value to a Promise
    run: cd /home/learner/lab/mapped-types && grep -q 'Promise<T\[K\]>' promised.ts && echo ok
    expect: ok
  - name: Running it prints the awaited value
    run: cd /home/learner/lab/mapped-types && node promised.ts
    expect: '3'
solution: |
  cd ~/lab/mapped-types
  cat > promised.ts <<'EOF'
  type Promised<T> = { [K in keyof T]: Promise<T[K]> }
  type Api = { count: number; label: string }
  const value: Promised<Api> = {
    count: Promise.resolve(3),
    label: Promise.resolve("hi"),
  }
  value.count.then((c) => console.log(c))
  EOF
  tsc --noEmit --strict promised.ts
  node promised.ts
```

```task
id: mt-value-nullable
title: Make every value nullable
goal: |
  Still in `~/lab/mapped-types`, write `nullable.ts` with a mapped type `Nullable<T> = { [K in keyof T]: T[K] | null }`, apply it to `type Point = { x: number; y: number }`, and build a value with `x` set to a number and `y` set to `null`. Print `value.y ?? -1`.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  -1
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'Each value becomes `T[K] | null`, so `y` may be `null`.'
  - 'Set `{ x: 5, y: null }`.'
  - '`value.y ?? -1` falls back to `-1` when `y` is null.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict nullable.ts && echo clean
    expect: clean
  - name: It widens each value with null
    run: cd /home/learner/lab/mapped-types && grep -q 'T\[K\] | null' nullable.ts && echo ok
    expect: ok
  - name: Running it prints the fallback for the null member
    run: cd /home/learner/lab/mapped-types && node nullable.ts
    expect: '-1'
solution: |
  cd ~/lab/mapped-types
  cat > nullable.ts <<'EOF'
  type Nullable<T> = { [K in keyof T]: T[K] | null }
  type Point = { x: number; y: number }
  const value: Nullable<Point> = { x: 5, y: null }
  console.log(value.y ?? -1)
  EOF
  tsc --noEmit --strict nullable.ts
  node nullable.ts
```
