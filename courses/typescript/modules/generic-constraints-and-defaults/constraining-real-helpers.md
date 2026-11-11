---
id: constraining-real-helpers
title: "Constraining real helpers"
summary: "This lesson puts the module's pieces to work on two helpers you would actually write — a `pluck` that reads one field from every object in an array, and a `merge` that combines two objects — and shows how the right constraint turns a vague error into a precise one. `pluck<T, K extends keyof T>` keeps each column's exact type and rejects a misspelled field with a message that lists the real keys; `merge<T extends object, U extends object>` returns the intersection `T & U` and refuses a primitive before it becomes a silent bug. The through-line: a good constraint is not red tape, it is what makes the compiler's errors worth reading."
minutes: 25
objectives:
  - "Write a `pluck<T, K extends keyof T>(items, key)` that keeps the field's exact type"
  - "Read the precise key-list error a `keyof` constraint produces on a typo"
  - "Return an intersection `T & U` from a `merge` of two constrained objects"
  - "Reject a primitive argument with `T extends object` before it becomes a bug"
  - "Judge a constraint by the quality of the error it gives when broken"
sources:
  - title: "TypeScript Handbook: Using type parameters in generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#using-type-parameters-in-generic-constraints
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "MDN: Array.prototype.map()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: reference
    note: "The runtime operation `pluck` is built on. The constraint's job is to type the result of mapping each object to one of its fields."
  - title: "TypeScript Handbook: Object spread"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-1.html#object-spread-and-rest
    kind: docs
    note: "The `{ ...a, ...b }` spread behind `merge`. The type side of combining two objects is the intersection `T & U`, which the constraint on each parameter makes safe."
---

## pluck: one column, exact types

A `pluck` helper reads a single field from every object in an array — the names out of a list of users, say. The constraint that makes it type-safe is the same `K extends keyof T` from earlier in this module, now earning its keep on a real function. The key must be a real key of the element type, and the result is an array of exactly that field's type:

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/helpers
$ cd ~/lab/generic-constraints-and-defaults/helpers
$ cat > pluck.ts <<'EOF'
function pluck<T, K extends keyof T>(items: T[], key: K): T[K][] {
  return items.map((it) => it[key])
}
const users = [{ name: "Ada", age: 36 }, { name: "Grace", age: 45 }]
const names = pluck(users, "name")
const ages = pluck(users, "age")
console.log(names.join(", "))
console.log(ages.reduce((a, b) => a + b, 0))
EOF
$ node pluck.ts
Ada, Grace
81
```

The return type `T[K][]` is "an array of the type at key `K`." So `pluck(users, "name")` is `string[]` and `pluck(users, "age")` is `number[]` — which is why `names.join(", ")` and `ages.reduce(...)` both type-check without a cast: `join` is a string-array method, `reduce` adds numbers. The constraint carried each column's real type all the way to the result. Confirm the types in a declaration:

```console runnable
$ tsc --declaration --emitDeclarationOnly pluck.ts
$ cat pluck.d.ts
declare function pluck<T, K extends keyof T>(items: T[], key: K): T[K][];
declare const users: {
    name: string;
    age: number;
}[];
declare const names: string[];
declare const ages: number[];
```

`names` is `string[]`, `ages` is `number[]`. One function, two columns, two precise result types.

## A typo gives a message worth reading

The reason to prefer `K extends keyof T` over `key: string` is what happens when you get the key wrong. The constraint makes the compiler list the keys that would have worked:

```console runnable
$ cat > typo.ts <<'EOF'
function pluck<T, K extends keyof T>(items: T[], key: K): T[K][] {
  return items.map((it) => it[key])
}
const users = [{ name: "Ada", age: 36 }]
pluck(users, "email")
EOF
$ tsc --noEmit typo.ts
typo.ts(5,14): error TS2345: Argument of type '"email"' is not assignable to parameter of type '"age" | "name"'.
```

`"email"` is not assignable to `"age" | "name"` — the message names the valid keys. With `key: string`, `"email"` would compile and `pluck` would return an array of `undefined`, a bug you would chase at runtime. The constraint converted a silent runtime failure into a compile error that tells you the fix. That is the measure of a good constraint.

```quiz
id: gc-pluck-return
question: "What is the result type of `pluck(users, \"age\")` for `pluck<T, K extends keyof T>(items: T[], key: K): T[K][]`, where `users` is `{ name: string; age: number }[]`?"
options:
  - text: "`number[]` — an array of the `age` field's type"
    correct: true
  - "`(string | number)[]` — the union of all field types"
  - "`string[]`"
  - "`unknown[]`"
explain: "`T[K][]` is an array of the type at the chosen key. With `K` inferred as `\"age\"`, that is `number[]`, so array-of-number methods work on the result without a cast."
```

## merge: constrain to object, return the intersection

The second helper combines two objects into one. Spreading them at runtime is `{ ...a, ...b }`; the type that describes the combined result is the **intersection** `T & U`. Constrain each parameter to `object` so the inputs really are spreadable:

```console runnable
$ cat > merge.ts <<'EOF'
function merge<T extends object, U extends object>(a: T, b: U): T & U {
  return { ...a, ...b }
}
const full = merge({ name: "Ada" }, { age: 36 })
console.log(full.name, full.age)
EOF
$ node merge.ts
Ada 36
```

`merge({ name: "Ada" }, { age: 36 })` returns a value typed `{ name: string } & { age: number }`, so `full.name` and `full.age` both exist — the intersection carries every member of both inputs. The declaration shows the combined type verbatim:

```console runnable
$ tsc --declaration --emitDeclarationOnly merge.ts
$ cat merge.d.ts
declare function merge<T extends object, U extends object>(a: T, b: U): T & U;
declare const full: {
    name: string;
} & {
    age: number;
};
```

## The object constraint stops a primitive early

Without `extends object`, a caller could pass a number as the second argument; the spread would ignore it at runtime and you would get a surprising result with no warning. The constraint refuses it at the call, with `TS2345`:

```console runnable
$ cat > badmerge.ts <<'EOF'
function merge<T extends object, U extends object>(a: T, b: U): T & U {
  return { ...a, ...b }
}
merge({ name: "Ada" }, 42)
EOF
$ tsc --noEmit badmerge.ts
badmerge.ts(4,24): error TS2345: Argument of type 'number' is not assignable to parameter of type 'object'.
```

`42` is not an `object`, so the call is rejected where it is written. The constraint encodes the helper's real precondition — *these must be objects* — and the compiler enforces it with a clear message. A constraint is documentation the compiler checks: it says what the function needs, and it turns a violation into an error you can act on instead of a value you have to debug.

```quiz
id: gc-merge-intersection
question: "Why does `merge<T extends object, U extends object>(a: T, b: U): T & U` return `T & U` rather than `T | U`?"
options:
  - text: "The result has every member of both inputs, which is an intersection; a union would have only the members they share"
    correct: true
  - "`&` is required syntax for generic returns"
  - "`T | U` would not compile"
  - "Intersection and union mean the same thing for objects"
explain: "Merging produces a value with all of `a`'s members and all of `b`'s, so the type is the intersection `T & U`. A union `T | U` would describe a value that is one or the other, exposing only common members."
```

```mistakes
- **Typing a key parameter as `string`.** It compiles a typo and returns `undefined[]`. `K extends keyof T` catches the typo and keeps the field's type; prefer it in every accessor helper.
- **Returning a value-type union from `pluck`.** `T[K][]` is the one column's type; a hand-written `(string | number)[]` throws away the precision the constraint provides.
- **Leaving `merge`'s parameters unconstrained.** Without `extends object`, a primitive argument is accepted and silently dropped by the spread. The constraint makes the precondition real.
- **Returning `T | U` from a merge.** The combined object has both shapes, so it is `T & U`. A union would hide every member that is not common to both.
```

## Practice

```task
id: gc-pluck-helper
title: Write and use a typed pluck
goal: |
  Work in `~/lab/generic-constraints-and-defaults/helpers`. Write `cols.ts` with a function `pluck<T, K extends keyof T>(items: T[], key: K): T[K][]` that maps each item to its `key`. Use it on `[{ id: 1, tag: "a" }, { id: 2, tag: "b" }]` to pull the `id` column, then print its sum.

  The output must be exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/helpers
hints:
  - 'The signature is `<T, K extends keyof T>(items: T[], key: K): T[K][]`.'
  - 'Pull the ids with `pluck(rows, "id")`; the result is `number[]`.'
  - 'Sum with `.reduce((a, b) => a + b, 0)`.'
checks:
  - name: It plucks the id column and sums it
    run: cd /home/learner/lab/generic-constraints-and-defaults/helpers && node cols.ts
    expect: "3"
  - name: The key is constrained by keyof
    run: cd /home/learner/lab/generic-constraints-and-defaults/helpers && grep -q 'keyof T' cols.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/helpers
  cat > cols.ts <<'EOF'
  function pluck<T, K extends keyof T>(items: T[], key: K): T[K][] {
    return items.map((it) => it[key])
  }
  const rows = [{ id: 1, tag: "a" }, { id: 2, tag: "b" }]
  const ids = pluck(rows, "id")
  console.log(ids.reduce((a, b) => a + b, 0))
  EOF
  node cols.ts
```

```task
id: gc-merge-helper
title: Merge two objects and reject a primitive
goal: |
  Still in `~/lab/generic-constraints-and-defaults/helpers`, write `combine.ts` with a function `merge<T extends object, U extends object>(a: T, b: U): T & U` that returns `{ ...a, ...b }`. Use it to merge `{ host: "localhost" }` and `{ port: 8080 }`, and print `host:port`:

  ```
  localhost:8080
  ```

  The file must type-check under strict, and the `extends object` constraint must be present so a primitive second argument would be rejected.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/helpers
hints:
  - 'Constrain both parameters: `<T extends object, U extends object>`.'
  - 'Return the spread `{ ...a, ...b }`, typed `T & U`.'
  - 'Print `` `${full.host}:${full.port}` `` with a template literal.'
checks:
  - name: It merges and prints host:port
    run: cd /home/learner/lab/generic-constraints-and-defaults/helpers && tsc --noEmit --strict combine.ts && node combine.ts
    expect: localhost:8080
  - name: Both parameters are constrained to object
    run: cd /home/learner/lab/generic-constraints-and-defaults/helpers && grep -q 'T extends object' combine.ts && grep -q 'U extends object' combine.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/helpers
  cat > combine.ts <<'EOF'
  function merge<T extends object, U extends object>(a: T, b: U): T & U {
    return { ...a, ...b }
  }
  const full = merge({ host: "localhost" }, { port: 8080 })
  console.log(`${full.host}:${full.port}`)
  EOF
  node combine.ts
```
