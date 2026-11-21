---
id: building-helpers-with-keyof
title: "Building helpers with keyof"
summary: "`keyof` and indexed access together give a typed `get(obj, key)` whose return type is exactly the type stored at that key and which rejects a key the object does not have, all at compile time. The shape is `function get<T, K extends keyof T>(obj: T, key: K): T[K]`. The constraint `K extends keyof T` makes the key safe and the `T[K]` return type precise, and without it the body does not type-check. This lesson builds `get`, a `setProp` whose value must match the member type and a `pluck` that reads one field across an array, and it reads the inferred types back from the compiler at each step."
minutes: 26
objectives:
  - "Write `get<T, K extends keyof T>(obj: T, key: K): T[K]` and run it"
  - "Explain why the body fails to type-check without the `keyof` constraint"
  - "Read the precise return type the compiler infers at each call"
  - "Type a setter so its value must match the member type with `T[K]`"
  - "Read one field across an array with a `pluck` helper"
sources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "The full chapter on the type parameters and constraints these helpers use. [[generic-constraints-and-defaults]] covers `K extends keyof T` in more depth."
  - title: "MDN: Array.prototype.map"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: docs
    note: "The runtime method `pluck` is built on. This lesson adds the types: a `map` over a `T[]` that reads key `K` gives a `T[K][]`."
---

## A typed get needs the constraint

The goal is a function that reads a property by name and returns the right type, so `get(user, "name")` is a `string` and `get(user, "id")` is a `number`. That needs two type parameters, one for the object and one for the key, and the key's type has to be tied to the object's keys. Leave the constraint off and the body does not compile:

```console runnable
$ cd ~/lab/keyof-and-indexed-access

$ cat > get.ts <<'EOF'
function get<T, K>(obj: T, key: K): T[K] {
  return obj[key]
}
EOF

$ tsc --noEmit get.ts
get.ts(1,37): error TS2536: Type 'K' cannot be used to index type 'T'.
get.ts(2,10): error TS2536: Type 'K' cannot be used to index type 'T'.
```

There are two `TS2536` errors. With `K` unconstrained, `K` could be any type at all, such as `boolean` or `object`, so the compiler can neither form the return type `T[K]` nor allow `obj[key]` in the body. Nothing says that `K` is a key of `T`. The fix is the constraint `K extends keyof T`, which promises that `K` is one of `T`'s keys:

```console runnable
$ cat > get.ts <<'EOF'
function get<T, K extends keyof T>(obj: T, key: K): T[K] {
  return obj[key]
}
const user = { id: 1, name: "Ada", admin: true }
const theName = get(user, "name")
const theId = get(user, "id")
console.log(theName)
console.log(theId)
console.log(typeof theName, typeof theId)
EOF

$ tsc --noEmit get.ts

$ node get.ts
Ada
1
string number
```

Now it type-checks and runs. `get(user, "name")` returned `"Ada"` and `get(user, "id")` returned `1`, and the `typeof` line confirms they are a `string` and a `number` at runtime. The constraint did two jobs at once: it made `obj[key]` legal in the body, and it made `T[K]` a precise return type instead of an error.

## The return type is exact at each call

The benefit shows in the types. Emit a declaration file for the same `get.ts` and see what the compiler inferred for each call:

```console runnable
$ tsc --declaration --emitDeclarationOnly get.ts

$ cat get.d.ts
declare function get<T, K extends keyof T>(obj: T, key: K): T[K];
declare const user: {
    id: number;
    name: string;
    admin: boolean;
};
declare const theName: string;
declare const theId: number;
```

`theName` is `string` and `theId` is `number`. Each is the exact type for the key passed to that call, not a shared `string | number | boolean`. `T[K]` resolves at each call site, so passing `"name"` makes the return type `T["name"]`, which is `string`. A plain `(obj: object, key: string) => any` helper would lose all of that.

```quiz
id: helper-return
question: "With `function get<T, K extends keyof T>(obj: T, key: K): T[K]`, what is the type of `get({ age: 40 }, \"age\")`?"
options:
  - text: "`number`, because `T[K]` resolves to the type at the `age` key for this call"
    correct: true
  - "`any`, because the key is known only at runtime"
  - "`string | number`, because the key could name any property"
  - "`\"age\"`, the key that was passed"
explain: "The return type `T[K]` is computed for each call. Here `T` is `{ age: number }` and `K` is `\"age\"`, so `T[K]` is `number`. That precision is what indexed access gives over a hand-written `any`."
```

## A wrong key is caught at the call

Because `key` has the type `K` and `K extends keyof T`, a key the object does not have is rejected at the call:

```console runnable
$ cat > badkey.ts <<'EOF'
function get<T, K extends keyof T>(obj: T, key: K): T[K] {
  return obj[key]
}
const user = { id: 1, name: "Ada", admin: true }
const oops = get(user, "email")
EOF

$ tsc --noEmit badkey.ts
badkey.ts(5,24): error TS2345: Argument of type '"email"' is not assignable to parameter of type '"admin" | "id" | "name"'.
```

`"email"` is not in `keyof typeof user`, so `TS2345` fires at the call and lists the keys that are allowed. The program never reads a missing property or gets an `undefined` from it, because the mistake is a compile error.

## A setter whose value must match the key

Indexed access is as useful for a parameter type. A setter needs the value to match the type stored at the key, which is `T[K]` in a parameter:

```console runnable
$ cat > setprop.ts <<'EOF'
function setProp<T, K extends keyof T>(obj: T, key: K, value: T[K]): void {
  obj[key] = value
}
const user = { id: 1, name: "Ada", admin: false }
setProp(user, "admin", true)
console.log(user.admin)
EOF

$ node setprop.ts
true
```

`setProp(user, "admin", true)` is allowed because `T["admin"]` is `boolean` and `true` is a `boolean`. Give it a value of the wrong type and it is rejected:

```console runnable
$ cat > setbad.ts <<'EOF'
function setProp<T, K extends keyof T>(obj: T, key: K, value: T[K]): void {
  obj[key] = value
}
const user = { id: 1, name: "Ada", admin: false }
setProp(user, "name", 99)
EOF

$ tsc --noEmit setbad.ts
setbad.ts(5,23): error TS2345: Argument of type 'number' is not assignable to parameter of type 'string'.
```

`T["name"]` is `string`, so the number `99` is `TS2345`. The key and the value are checked together. `setProp(user, "name", 99)` is wrong not because `"name"` is a bad key, but because `99` is the wrong type for that key.

## Reading one field across an array

The same two type parameters give a typed `pluck` that pulls one field out of every element. The element type is `T`, the key is `K extends keyof T` and the result is an array of the member type, `T[K][]`:

```console runnable
$ cat > pluck.ts <<'EOF'
function pluck<T, K extends keyof T>(items: T[], key: K): T[K][] {
  return items.map((item) => item[key])
}
const users = [
  { id: 1, name: "Ada" },
  { id: 2, name: "Lin" },
]
const names = pluck(users, "name")
console.log(names.join(", "))
EOF

$ node pluck.ts
Ada, Lin
```

`pluck(users, "name")` is typed `string[]`, because the compiler knows each element's `name` is a `string`. The declaration file confirms it:

```console runnable
$ tsc --declaration --emitDeclarationOnly pluck.ts

$ cat pluck.d.ts
declare function pluck<T, K extends keyof T>(items: T[], key: K): T[K][];
declare const users: {
    id: number;
    name: string;
}[];
declare const names: string[];
```

`users` is an array of `{ id: number; name: string }` objects, inferred from the literal. `names` is `string[]`, so the precise element type came through `map`. The three helpers, `get`, `setProp` and `pluck`, show the usual way `keyof` and indexed access work together: a key parameter constrained by `keyof T` and a value type read with `T[K]`.

```mistakes
- **Leaving `K` unconstrained.** `function get<T, K>(obj: T, key: K): T[K]` is `TS2536`, because `K` might not be a key of `T`. Always write `K extends keyof T`.
- **Typing the key as `string`.** On a generic `T`, `obj[key]` with `key: string` is `TS7053`, and even with a cast the helper accepts any string and loses the precise return type. Type the key as `K extends keyof T` to tie it to the object.
- **Returning `any` or `T[keyof T]`.** `T[keyof T]` is the union of all the value types, not the one for the key passed. Return `T[K]` so each call gets its exact type.
- **Forgetting `T[K]` in a setter's value.** A setter whose `value` is typed `any` lets callers write the wrong type to a key. Type it `value: T[K]`.
```

## Practice

```task
id: helper-get
title: Build and run a typed get
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `getter.ts` with a function `get<T, K extends keyof T>(obj: T, key: K): T[K]` that returns `obj[key]` and a `const config = { host: "localhost", port: 8080 }`. Print the results of `get(config, "host")` and `get(config, "port")`.

  It must type-check and, when run, print exactly:

  ```
  localhost
  8080
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'The signature is `function get<T, K extends keyof T>(obj: T, key: K): T[K]`.'
  - 'The body is a single `return obj[key]`.'
  - 'Print each call with `console.log`.'
checks:
  - name: The helper type-checks cleanly
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit getter.ts && echo clean
    expect: clean
  - name: It reads both properties at their real types
    run: cd /home/learner/lab/keyof-and-indexed-access && node getter.ts
    expect: |
      localhost
      8080
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > getter.ts <<'EOF'
  function get<T, K extends keyof T>(obj: T, key: K): T[K] {
    return obj[key]
  }
  const config = { host: "localhost", port: 8080 }
  console.log(get(config, "host"))
  console.log(get(config, "port"))
  EOF
  tsc --noEmit getter.ts
  node getter.ts
```

```task
id: helper-pluck
title: Pluck one field from an array
goal: |
  Still in `~/lab/keyof-and-indexed-access`, write `pick.ts` with a function `pluck<T, K extends keyof T>(items: T[], key: K): T[K][]` that maps each item to `item[key]` and an array `const books = [{ title: "A", pages: 100 }, { title: "B", pages: 250 }]`. Sum the result of `pluck(books, "pages")` and print it.

  Running it must print exactly:

  ```
  350
  ```

  The file must also type-check cleanly, which shows that `pluck(books, "pages")` is `number[]` and that `reduce` over it adds numbers.
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'The return type is `T[K][]`, an array of the member type.'
  - 'For `"pages"`, the result is `number[]`, so you can sum it.'
  - 'Sum with `.reduce((a, b) => a + b, 0)`.'
checks:
  - name: The pluck helper type-checks cleanly
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit pick.ts && echo clean
    expect: clean
  - name: It plucks the numeric field and sums it
    run: cd /home/learner/lab/keyof-and-indexed-access && node pick.ts
    expect: '350'
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > pick.ts <<'EOF'
  function pluck<T, K extends keyof T>(items: T[], key: K): T[K][] {
    return items.map((item) => item[key])
  }
  const books = [{ title: "A", pages: 100 }, { title: "B", pages: 250 }]
  const total = pluck(books, "pages").reduce((a, b) => a + b, 0)
  console.log(total)
  EOF
  tsc --noEmit pick.ts
  node pick.ts
```
