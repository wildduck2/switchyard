---
id: constraining-real-helpers
title: "Constraining real helpers"
summary: "This lesson uses the module's pieces on two helpers you are likely to write, a `pluck` that reads one field from every object in an array and a `merge` that combines two objects. `pluck<T, K extends keyof T>` keeps the exact type of each column and rejects a misspelled field with a message that lists the real keys. `merge<T extends object, U extends object>` returns the intersection `T & U` and rejects a primitive argument at the call. In both, the constraint states what the function needs, and the compiler's error says exactly what went wrong."
minutes: 25
objectives:
  - "Write a `pluck<T, K extends keyof T>(items, key)` that keeps the field's exact type"
  - "Read the error that lists the valid keys when a `keyof` constraint meets a typo"
  - "Return an intersection `T & U` from a `merge` of two constrained objects"
  - "Reject a primitive argument with `T extends object` before it becomes a bug"
  - "Judge a constraint by how clear its error is when a call breaks it"
sources:
  - title: "TypeScript Handbook: Using type parameters in generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#using-type-parameters-in-generic-constraints
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "MDN: Array.prototype.map()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: reference
    note: "The runtime method that `pluck` is built on. The constraint types the result of mapping each object to one of its fields."
  - title: "TypeScript 2.1 release notes: Object spread and rest"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-1.html#object-spread-and-rest
    kind: docs
    note: "The `{ ...a, ...b }` spread that `merge` uses. On the type side, the combined object is the intersection `T & U`."
---

## pluck reads one column with its exact type

A `pluck` helper reads a single field from every object in an array, such as the names from a list of users. The constraint that makes it type-safe is the `K extends keyof T` from earlier in this module. The key must be a real key of the element type, and the result is an array of that field's type:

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

The return type `T[K][]` is an array of the type stored at key `K`. So `pluck(users, "name")` is `string[]` and `pluck(users, "age")` is `number[]`, which is why `ages.reduce((a, b) => a + b, 0)` type-checks without a cast, since the compiler knows `a` and `b` are numbers. A declaration file confirms the types:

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

`names` is `string[]` and `ages` is `number[]`, two exact result types from one function.

## A typo gets an error that lists the keys

The constraint matters most when you get the key wrong, because the compiler then lists the keys that would have worked:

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

`"email"` is not assignable to `"age" | "name"`, so the message names the valid keys. With `key: string`, the lookup `it[key]` would not compile, and a cast that silenced that error would let `"email"` through to return an array of `undefined` at runtime. The constraint turns that runtime bug into a compile error that shows the fix.

```quiz
id: gc-pluck-return
question: "What is the result type of `pluck(users, \"age\")` for `pluck<T, K extends keyof T>(items: T[], key: K): T[K][]`, where `users` is `{ name: string; age: number }[]`?"
options:
  - text: "`number[]`, an array of the type of the `age` field"
    correct: true
  - "`(string | number)[]`, the union of all field types"
  - "`string[]`, because keys are strings"
  - "`unknown[]`, because `T` is not written at the call"
explain: "`T[K][]` is an array of the type at the chosen key. With `K` inferred as `\"age\"`, that is `number[]`, so number methods work on the elements without a cast."
```

## merge returns the intersection

The second helper combines two objects into one. At runtime that is the spread `{ ...a, ...b }`, and the type of the combined result is the intersection `T & U`. Each parameter is constrained to `object`, so only objects are accepted:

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

`merge({ name: "Ada" }, { age: 36 })` returns a value typed `{ name: string } & { age: number }`, so `full.name` and `full.age` both exist, because the intersection has every member of both inputs. The declaration file shows the combined type:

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

The intersection describes the result exactly only when the two objects have different keys. When both have the same key with different types, the spread keeps the value from `b`, but `T & U` intersects the two property types, so `merge({ id: 1 }, { id: "a" }).id` is typed `never` while the value is `"a"`.

## The object constraint stops a primitive early

Without `extends object`, a caller could pass a number as the second argument. The spread ignores a number at runtime, but the result type keeps it, so the unconstrained version types `merge({ name: "Ada" }, 42)` as `{ name: string } & 42`. Calling `.toFixed(2)` on that result compiles and then fails with a `TypeError` at runtime. The constraint rejects the call instead, with `TS2345`:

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

`42` is not an `object`, so the call is rejected where it is written. The constraint states what the helper needs, that both arguments are objects, and the compiler checks it at every call. A violation becomes an error you can act on instead of a value you have to debug.

```quiz
id: gc-merge-intersection
question: "Why does `merge<T extends object, U extends object>(a: T, b: U): T & U` return `T & U` rather than `T | U`?"
options:
  - text: "The result has every member of both inputs, which is an intersection, while a union would allow only the members they share"
    correct: true
  - "A generic function cannot return a union of its type parameters"
  - "`T | U` would not compile"
  - "Intersection and union mean the same thing for objects"
explain: "Merging produces a value with all the members of `a` and all the members of `b`, so the type is the intersection `T & U`. A union `T | U` describes a value that is one or the other, so it allows only the members they share."
```

```mistakes
- **Typing a key parameter as `string`.** On a generic `T`, `it[key]` is then `TS7053`, and a cast that silences it lets a typo return an array of `undefined`. `K extends keyof T` catches the typo and keeps the type of the field, so use it in every accessor helper.
- **Returning a union of value types from `pluck`.** `T[K][]` is the type of the one column, and a hand-written `(string | number)[]` throws away the exact type the constraint provides.
- **Leaving the parameters of `merge` unconstrained.** Without `extends object`, a primitive argument is accepted, the spread drops it at runtime and the result type still claims to include it.
- **Returning `T | U` from a merge.** The combined object has both shapes, so it is `T & U`. A union would hide every member that is not common to both.
- **Trusting `T & U` when keys overlap.** The spread keeps the later value, but the intersection combines both property types, so a key with a `number` in one object and a `string` in the other is typed `never`.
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
  - 'Pull the ids with `pluck(rows, "id")`, which returns `number[]`.'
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
  Still in `~/lab/generic-constraints-and-defaults/helpers`, write `combine.ts` with a function `merge<T extends object, U extends object>(a: T, b: U): T & U` that returns `{ ...a, ...b }`. Use it to merge `{ host: "localhost" }` and `{ port: 8080 }` and print `host:port`:

  ```
  localhost:8080
  ```

  The file must type-check under `strict`, and the `extends object` constraints must be present so that a primitive argument is rejected.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/helpers
hints:
  - 'Constrain both parameters, as in `<T extends object, U extends object>`.'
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
