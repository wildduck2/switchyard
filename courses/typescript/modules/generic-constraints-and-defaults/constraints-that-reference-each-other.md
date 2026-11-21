---
id: constraints-that-reference-each-other
title: "Constraints that reference each other"
summary: "A constraint does not have to name a fixed type. It can name another type parameter. The most important case is `K extends keyof T`, which limits one parameter to the keys of another. It makes a type-safe `get(obj, key)` possible, where the key must be a real key of the object and the return type `T[K]` is the type stored under that key. This lesson builds that function, reads the return type the compiler works out at each call and shows a key the object does not have fail with a `TS2345` that names the keys it accepts."
minutes: 25
objectives:
  - "Bound one type parameter by another, as in `K extends keyof T`"
  - "Explain what `keyof T` is: the union of a type's key names"
  - "Return the type stored under a key with the indexed access type `T[K]`"
  - "Read the exact return type a two-parameter generic gets at each call"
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
    note: "The `T[K]` syntax this lesson uses as a return type. `keyof` and indexed access work as a pair, and [[keyof-and-indexed-access]] covers both in depth. This lesson uses only enough of them to constrain a key."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: reference
    note: "The runtime `obj[key]` lookup that the typed `get` performs. TypeScript checks before the code runs that `key` is a key the object has."
---

## A constraint can name another parameter

Every constraint so far named a fixed shape, such as `{ length: number }`. The type after `extends` can be any type, and a type parameter is a type, so a constraint can refer to another parameter in the same list. That ties two parameters together, and the usual example is a key and the object it indexes.

The piece that makes it work is `keyof T`. The `keyof` operator takes a type and gives back the union of its key names as literal types, so for `{ name: string; age: number }`, `keyof` gives `"name" | "age"`. `K extends keyof T` then means that `K` must be one of the keys of `T`. Here it is on a `get` function:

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

The second parameter is bounded by the first. `T` is inferred from `obj`, so `keyof T` becomes `"name" | "age"`, and `K` must be one of those. The return type `T[K]` is an *indexed access type*, the type that `T` stores under the key `K`. The compiler works it out at each call, so `get(user, "name")` returns `string` and `get(user, "age")` returns `number`. At runtime it is a plain `obj[key]` lookup, and the types prove before the code runs that the lookup is valid.

## Read the return types the compiler derives

Each call gets the exact type of the field it asked for. A declaration file shows it:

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

`n` is `string` and `a` is `number`. One function called with two different keys gave two different return types, because `T[K]` is computed from the `K` that each call inferred. Without the second type parameter this does not work. With `key: keyof T`, the key is still checked, but the return type is `T[keyof T]`, the union of every field type, so `get(user, "name")` is `string | number` and the caller has to narrow it. With `key: string`, the lookup does not compile at all, and `obj[key]` fails with `TS7053`, because a `string` cannot index an unconstrained `T`.

```quiz
id: gc-keyof-meaning
question: "For `type P = { x: number; y: number }`, what is `keyof P`?"
options:
  - text: "`\"x\" | \"y\"`, the union of the key names as literal types"
    correct: true
  - "`number`, the union of the value types"
  - "`{ x: number; y: number }`, the type itself"
  - "`string`, because any string can name a key"
explain: "`keyof` produces the union of a type's keys as string literal types. The value types come from an indexed access such as `P[\"x\"]`."
```

## A key the object lacks is rejected

The constraint matters most when a caller asks for a key that does not exist. The compiler rejects the call, and the error names the keys that would have worked:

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

The error is `TS2345`, because `"email"` is not assignable to `"age" | "name"`. The parameter type is not `string` but the union of keys that the constraint computed from `user`, so the message lists the only keys it accepts. A typo in a property name is caught at compile time with a message that shows the fix, instead of turning into a silent `undefined` at runtime. That is the reason to write `K extends keyof T` instead of `key: string`.

```quiz
id: gc-tk-return
question: "In `function get<T, K extends keyof T>(obj: T, key: K): T[K]`, what does the return type `T[K]` mean?"
options:
  - text: "The type stored under key `K` in `T`, worked out at each call from the actual key"
    correct: true
  - "An array of `T` indexed by number"
  - "The union of every value type in `T`"
  - "The type of the key itself, such as `\"name\"`"
explain: "`T[K]` is an indexed access type, the type of the member at key `K`. Because `K` is inferred at each call, the return type is the exact type of the field that call asked for."
```

```mistakes
- **Typing the key as `string`.** On a generic `T`, `obj[key]` with `key: string` is `TS7053`, and silencing that error lets a typo through to a silent `undefined`. `K extends keyof T` catches the typo at the call.
- **Typing the key as `keyof T` with no second parameter.** `key: keyof T` still rejects a typo, but the return type becomes `T[keyof T]`, the union of every field type, and the caller has to narrow it. `K extends keyof T` keeps the type of the one field.
- **Writing the return type as `T` or as a union of value types.** The return type is `T[K]`, the type of the one field. `T` is the type of the whole object, and a union such as `string | number` makes the caller narrow.
- **Expecting `keyof` to give value types.** `keyof T` gives the keys. The value types are an indexed access, `T[keyof T]`, which [[keyof-and-indexed-access]] covers.
- **Expecting `keyof` to give only string literals.** `keyof` also includes number and symbol keys when a type has them. For a type with a string index signature, such as `{ [k: string]: number }`, `keyof` is `string | number`, because JavaScript turns a number key into a string.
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
  - 'It takes two type parameters, `<T, K extends keyof T>`.'
  - 'Return `obj[key]`, and declare the return type as `T[K]`.'
  - 'Pass each result straight to `console.log`.'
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
  Still in `~/lab/generic-constraints-and-defaults/keyof`, write `typo.ts` with the same `prop<T, K extends keyof T>` function and the object `{ id: 7, title: "Intro" }`, then call `prop` with the key `"name"`, a key the object does not have. Confirm the compiler rejects it with `TS2345`.

  Run `tsc --noEmit typo.ts` and read the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/keyof
hints:
  - 'The object has keys `id` and `title`, so `"name"` breaks the constraint.'
  - 'The error is `TS2345`, and it lists the acceptable keys.'
  - '`tsc` prints its errors on standard output, so `tsc --noEmit typo.ts | grep TS2345` finds the line.'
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
