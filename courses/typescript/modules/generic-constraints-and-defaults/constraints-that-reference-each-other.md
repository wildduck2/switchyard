---
id: constraints-that-reference-each-other
title: "Constraints that reference each other"
summary: "A constraint does not have to name a fixed type — it can name another type parameter. The most important case is `K extends keyof T`, which bounds one parameter by the keys of another, and it is what makes a type-safe `get(obj, key)` possible: the key must be a real key of the object, and the return type `T[K]` is the type stored under exactly that key. This lesson builds that function, reads the per-call return types the compiler derives, and watches a key the object does not have fail with a `TS2345` that names the keys it would accept."
minutes: 25
objectives:
  - "Bound one type parameter by another, as in `K extends keyof T`"
  - "Explain what `keyof T` is — the union of a type's key names"
  - "Return the type stored under a key with the indexed access type `T[K]`"
  - "Read the precise per-call return type a two-parameter generic derives"
  - "Recognize the `TS2345` that lists the valid keys when a key is wrong"
sources:
  - title: "TypeScript Handbook: Using type parameters in generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#using-type-parameters-in-generic-constraints
  - title: "TypeScript Handbook: The keyof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
resources:
  - title: "TypeScript Handbook: Indexed access types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: docs
    note: "The `T[K]` syntax this lesson returns. `keyof` and indexed access are a pair, and the module [[keyof-and-indexed-access]] gives both their own chapter; here you use just enough to constrain a key."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: reference
    note: "The runtime `obj[key]` lookup the typed `get` performs. TypeScript's job is to prove, before it runs, that `key` is a key the object actually has."
---

## A constraint can name another parameter

Every constraint so far named a fixed shape: `T extends { length: number }`. But the type after `extends` is just a type, and a type parameter is a type — so a constraint can refer to *another* parameter in the same list. This is how you tie two parameters together, and the canonical example is a key and the object it indexes.

First, the piece that makes it work: `keyof T`. The `keyof` operator takes a type and gives back the **union of its key names** as literal types. For `{ name: string; age: number }`, `keyof` is `"name" | "age"`. So `K extends keyof T` reads as "`K` must be one of `T`'s keys." Put it on a `get` function:

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/keyof
$ cd ~/lab/generic-constraints-and-defaults/keyof
$ cat > get.ts <<'EOF'
function get<T, K extends keyof T>(obj: T, key: K): T[K] {
  return obj[key]
}
const user = { name: "Ada", age: 36 }
console.log(get(user, "name"))
console.log(get(user, "age"))
EOF
$ node get.ts
Ada
36
```

Two parameters, and the second is bounded by the first. `T` is inferred from `obj`, `keyof T` becomes `"name" | "age"`, and `K` must be one of those. The return type `T[K]` — an **indexed access type** — is "the type `T` stores under key `K`." The compiler resolves it per call: `get(user, "name")` returns `string`, `get(user, "age")` returns `number`. At runtime it is a plain `obj[key]` lookup; the types just prove the lookup is valid first.

## Read the return types the compiler derives

The payoff is that each call gets the *exact* type of the field it asked for, not some lowest common denominator. Emit the declarations and see it:

```console runnable
$ cat > read.ts <<'EOF'
function get<T, K extends keyof T>(obj: T, key: K): T[K] {
  return obj[key]
}
const user = { name: "Ada", age: 36 }
const n = get(user, "name")
const a = get(user, "age")
EOF
$ tsc --declaration --emitDeclarationOnly read.ts
$ cat read.d.ts
declare function get<T, K extends keyof T>(obj: T, key: K): T[K];
declare const user: {
    name: string;
    age: number;
};
declare const n: string;
declare const a: number;
```

`n` is `string` and `a` is `number`. The same function, called with two different keys, produced two different return types — because `T[K]` is computed from the actual `K` each call inferred. Without the `K extends keyof T` link, you could not write this: a plain `key: string` would force the return to be the union of *all* field types (`string | number`), and the caller would have to narrow it back. The cross-referencing constraint is what keeps each result precise.

```quiz
id: gc-keyof-meaning
question: "For `type P = { x: number; y: number }`, what is `keyof P`?"
options:
  - text: "`\"x\" | \"y\"` — the union of the key names as literal types"
    correct: true
  - "`number | number` — the union of the value types"
  - "`{ x: number; y: number }` — the type itself"
  - "`string` — any key name"
explain: "`keyof` produces the union of a type's keys, as string-literal types. The value types are reached separately, with an indexed access like `P[\"x\"]`."
```

## A key the object lacks is rejected — with the list

The constraint earns its keep when a caller asks for a key that does not exist. The compiler rejects it, and the error *names the keys that would have worked*:

```console runnable
$ cat > bad.ts <<'EOF'
function get<T, K extends keyof T>(obj: T, key: K): T[K] {
  return obj[key]
}
const user = { name: "Ada", age: 36 }
get(user, "email")
EOF
$ tsc --noEmit bad.ts
bad.ts(5,11): error TS2345: Argument of type '"email"' is not assignable to parameter of type '"age" | "name"'.
```

`TS2345` — `"email"` is not assignable to `"age" | "name"`. The parameter type here is not `string`; it is the key union the constraint computed from `user`, so the message spells out the only acceptable keys. A typo in a property name is caught at compile time with a message that tells you the fix, instead of a silent `undefined` at runtime. That is the entire reason to reach for `K extends keyof T` instead of `key: string`.

```quiz
id: gc-tk-return
question: "In `function get<T, K extends keyof T>(obj: T, key: K): T[K]`, what does the return type `T[K]` mean?"
options:
  - text: "The type stored under key `K` in `T` — resolved per call from the actual key"
    correct: true
  - "An array of `T` indexed by number"
  - "The union of every value type in `T`"
  - "`T` or `K`, whichever is wider"
explain: "`T[K]` is an indexed access type: the type of the member at key `K`. Because `K` is inferred per call, the return type is the exact field type each call asked for."
```

```mistakes
- **Typing the key as `string` instead of `keyof T`.** `key: string` accepts any string, so a typo compiles and the return type collapses to the union of all fields. `K extends keyof T` catches the typo and keeps the per-field type.
- **Writing the return as `T` or a value-type union.** The whole point is `T[K]`: the one field's type. Returning `T` gives back the whole object type; returning `string | number` makes the caller narrow.
- **Expecting `keyof` to give value types.** `keyof T` is the *keys*. The values are an indexed access, `T[keyof T]`, which the module [[keyof-and-indexed-access]] covers.
- **Forgetting that `keyof` includes number and symbol keys.** For an object with numeric or symbol keys, `keyof` includes those too; for a plain record of string keys it is a union of string literals, as here.
```

## Practice

```task
id: gc-typed-get
title: Build a type-safe get
goal: |
  Work in `~/lab/generic-constraints-and-defaults/keyof`. Write `prop.ts` with a function `prop<T, K extends keyof T>(obj: T, key: K): T[K]` that returns `obj[key]`. Use it on the object `{ id: 7, title: "Intro", done: false }` to read the `title` and the `done` fields, and print each on its own line.

  The output must be exactly:

  ```
  Intro
  false
  ```
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/keyof
hints:
  - 'Two parameters: `<T, K extends keyof T>`.'
  - 'Return `obj[key]`; the return type is `T[K]`.'
  - 'Print the booleans and strings directly with `console.log`.'
checks:
  - name: It reads and prints the two fields
    run: cd /home/learner/lab/generic-constraints-and-defaults/keyof && node prop.ts
    expect: |
      Intro
      false
  - name: The key is constrained by keyof
    run: cd /home/learner/lab/generic-constraints-and-defaults/keyof && grep -q 'keyof T' prop.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/keyof
  cat > prop.ts <<'EOF'
  function prop<T, K extends keyof T>(obj: T, key: K): T[K] {
    return obj[key]
  }
  const task = { id: 7, title: "Intro", done: false }
  console.log(prop(task, "title"))
  console.log(prop(task, "done"))
  EOF
  node prop.ts
```

```task
id: gc-reject-key
title: Prove a bad key is rejected
goal: |
  Still in `~/lab/generic-constraints-and-defaults/keyof`, write `typo.ts` with the same `prop<T, K extends keyof T>` function and the object `{ id: 7, title: "Intro" }`, then call `prop` with the key `"name"` — a key the object does not have. Confirm the compiler rejects it with `TS2345`.

  Run `tsc --noEmit typo.ts` and capture the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/keyof
hints:
  - 'The object has keys `id` and `title`, so `"name"` breaks the constraint.'
  - 'The error is `TS2345`, and it lists the acceptable keys.'
  - 'Redirect stderr into the pipe to grep the message.'
checks:
  - name: The wrong key is rejected with TS2345
    run: cd /home/learner/lab/generic-constraints-and-defaults/keyof && tsc --noEmit typo.ts 2>&1 | grep -q 'TS2345' && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/keyof
  cat > typo.ts <<'EOF'
  function prop<T, K extends keyof T>(obj: T, key: K): T[K] {
    return obj[key]
  }
  const task = { id: 7, title: "Intro" }
  prop(task, "name")
  EOF
  tsc --noEmit typo.ts
```
