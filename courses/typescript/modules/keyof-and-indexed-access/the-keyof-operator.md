---
id: the-keyof-operator
title: "The keyof operator"
summary: "The `keyof` operator takes a type and hands back the union of its keys as string-literal types, so `keyof { x: number; y: number }` is `\"x\" | \"y\"`. It is the bridge from a type to the set of names you are allowed to index it by, and it is what makes a generic `get(obj, key)` reject a key the object does not have. This lesson applies `keyof` to object types, reads the union it produces, and shows the one display quirk that trips people up: the compiler prints a named alias back as `keyof User` to stay short, and only expands the members when you apply `keyof` to a shape written inline."
minutes: 22
objectives:
  - "Get the union of a type's keys with `keyof`"
  - "Read the key union the compiler produces, and know it is sorted"
  - "Force the compiler to print the expanded members instead of an alias name"
  - "Name the result `keyof any` and why it includes `symbol`"
  - "Separate a type's keys from the runtime strings `Object.keys` returns"
sources:
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "MDN: Object.keys"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/keys
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "`keyof` earns its keep inside a generic, where `K extends keyof T` ties a key parameter to a type parameter. The module [[generics]] is the background; here you only produce the key union itself."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The object types and unions `keyof` operates on. If the union-of-literals result is unfamiliar, this is the chapter that introduces literal types and unions."
---

## A type's keys as a union

Every object type has a set of property names. The `keyof` operator turns that set into a type — specifically, the **union of the keys as string-literal types**. So the keys of `{ x: number; y: number }` become the type `"x" | "y"`, a value that is allowed to be the string `"x"` or the string `"y"` and nothing else.

You cannot see a type at runtime, so to read what `keyof` produced you ask the compiler. The quickest way is to assign a value the union cannot hold and let the error print the union back:

```console runnable
$ mkdir -p ~/lab/keyof-and-indexed-access

$ cd ~/lab/keyof-and-indexed-access

$ cat > keys.ts <<'EOF'
const probe: keyof { x: number; y: number } = "z"
EOF

$ tsc --noEmit keys.ts
keys.ts(1,7): error TS2322: Type '"z"' is not assignable to type '"x" | "y"'.
```

The compiler expected `"x" | "y"` and got `"z"`, so it reported `TS2322` and, in doing so, printed the exact union `keyof` built. The keys are string literals joined by `|` — a value typed `keyof { x: number; y: number }` is one of those two strings, checked at compile time.

```quiz
id: keyof-what
question: "What is `keyof { a: number; b: string }`?"
options:
  - text: "`\"a\" | \"b\"` — the union of the keys as string literals"
    correct: true
  - "`number | string` — the union of the value types"
  - "`{ a: number; b: string }` — the type unchanged"
  - "`string[]` — an array of key names"
explain: "`keyof` produces the union of a type's keys, each as a string-literal type. The value types are what you get from indexed access (`T[K]`), covered in the next lesson."
```

## The keys come back sorted

Add more keys and the shape of the result does not change — it is still a union of string literals — but notice the order. Write the keys in one order and the compiler prints them in another:

```console runnable
$ cat > sorted.ts <<'EOF'
const probe: keyof { id: number; name: string; admin: boolean } = "email"
EOF

$ tsc --noEmit sorted.ts
sorted.ts(1,7): error TS2322: Type '"email"' is not assignable to type '"admin" | "id" | "name"'.
```

The type was written `id`, `name`, `admin`, but the union printed `"admin" | "id" | "name"` — alphabetical. The compiler sorts a union of string-literal keys when it displays it, so do not read anything into the order; `keyof` is a set of names, and a set has no order of its own.

## A named alias prints its name, not its members

There is a display quirk worth knowing before it confuses you. When the key union has a name, the compiler prints the name instead of expanding it — it is trying to keep messages short:

```console runnable
$ cat > named.ts <<'EOF'
type User = { id: number; name: string; admin: boolean }
type UserKey = keyof User
const k: UserKey = "email"
EOF

$ tsc --noEmit named.ts
named.ts(3,7): error TS2322: Type '"email"' is not assignable to type 'keyof User'.
```

Same mistake, but this time the message says `keyof User`, not `"admin" | "id" | "name"`. The union is identical — the compiler just chose the shorter name to print. The lesson for reading errors: when you see `keyof Something` in a message, mentally expand it to that type's keys. To make the compiler show the members, apply `keyof` to the shape written inline, as the first two examples did.

## keyof any, and the symbol key

Object keys in JavaScript are not only strings. A key can be a `number` or a `symbol` too, and `keyof` reflects that. The widest possible key type is `keyof any`:

```console runnable
$ cat > anykey.ts <<'EOF'
const wrong: keyof any = true
EOF

$ tsc --noEmit anykey.ts
anykey.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string | number | symbol'.
```

`keyof any` is `string | number | symbol` — the three kinds of value JavaScript allows as a property key. Most object types you write have only string keys, so their `keyof` is a union of string literals; but when you see `string | number | symbol`, that is `keyof` of a type too loose to pin the keys down.

```quiz
id: keyof-any
question: "What is `keyof any`?"
options:
  - text: "`string | number | symbol` — the three kinds of value usable as a property key"
    correct: true
  - "`string` — keys are always strings"
  - "`never` — `any` has no keys"
  - "`unknown`"
explain: "A JavaScript property key can be a string, a number, or a symbol, so `keyof any` is the union of all three. A specific object type narrows this to its actual keys."
```

## keyof is not Object.keys

One trap, because the names are so similar. `keyof T` is a **compile-time type** — the exact set of a type's keys. `Object.keys(obj)` is a **runtime function** that returns an array, and TypeScript types that array as `string[]`, not `(keyof T)[]`. The two do not line up:

```console runnable
$ cat > runtime.ts <<'EOF'
type User = { id: number; name: string }
const u: User = { id: 1, name: "Ada" }
const first: keyof User = Object.keys(u)[0]
EOF

$ tsc --noEmit runtime.ts
runtime.ts(3,7): error TS2322: Type 'string' is not assignable to type 'keyof User'.
```

`Object.keys(u)[0]` is a plain `string`, and a plain `string` is wider than `keyof User`, so the assignment is rejected. This is deliberate: an object at runtime can carry extra keys that its type never declared, so the standard library refuses to promise that `Object.keys` returns only the declared keys. When you need the typed keys, you assert or write a typed helper — but never assume `Object.keys` already gives you `keyof T`.

```mistakes
- **Thinking `keyof T` gives the value types.** It gives the *keys*. `keyof { a: number }` is `"a"`, not `number`. The value types come from indexed access, `T["a"]`, in the next lesson.
- **Reading meaning into the key order.** The compiler sorts the union alphabetically when it prints it. The written order of the properties is lost; `keyof` is an unordered set of names.
- **Expecting a named alias to print its members.** The compiler prints `keyof User` to stay short. Apply `keyof` to the shape inline when you want to see the literal union.
- **Assuming `Object.keys(obj)` is `(keyof T)[]`.** It is typed `string[]`, because an object can hold keys beyond those its type declares. The two are not interchangeable.
```

## Practice

```task
id: keyof-build-union
title: Read the key union of a type
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `shape.ts` with a type `Config = { host: string; port: number; secure: boolean }`, then a line `const k: keyof { host: string; port: number; secure: boolean } = "timeout"` that deliberately uses a key the shape does not have.

  Run `tsc --noEmit shape.ts` and confirm the error prints the full, sorted key union — proof you can read what `keyof` produced:

  ```
  shape.ts(2,7): error TS2322: Type '"timeout"' is not assignable to type '"host" | "port" | "secure"'.
  ```
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'Apply `keyof` to the object shape written inline so the compiler expands the members.'
  - 'The bad key `"timeout"` forces the compiler to print the union it expected.'
  - 'The printed union is alphabetical: `"host" | "port" | "secure"`.'
checks:
  - name: The error reveals the sorted key union
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit shape.ts 2>&1 | grep -q '"host" | "port" | "secure"' && echo ok
    expect: ok
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > shape.ts <<'EOF'
  type Config = { host: string; port: number; secure: boolean }
  const k: keyof { host: string; port: number; secure: boolean } = "timeout"
  EOF
  tsc --noEmit shape.ts
```

```task
id: keyof-valid-keys
title: Accept only real keys
goal: |
  Still in `~/lab/keyof-and-indexed-access`, write `valid.ts` with a type `Point = { x: number; y: number }` and a function `move(axis: keyof Point): string` that returns `"moving " + axis`. Call it with a real key and print the result, then confirm a wrong key is rejected.

  Running it must print exactly:

  ```
  moving x
  ```

  And `tsc --noEmit valid.ts` must be clean (the file only ever calls `move` with a real key).
setup: |
  mkdir -p /home/learner/lab/keyof-and-indexed-access
hints:
  - 'The parameter type is `keyof Point`, so only `"x"` or `"y"` are accepted.'
  - 'Call `move("x")` and `console.log` the result.'
  - 'A plain function returning a string needs no generics here.'
checks:
  - name: The file type-checks and only valid keys are used
    run: cd /home/learner/lab/keyof-and-indexed-access && tsc --noEmit valid.ts && echo clean
    expect: clean
  - name: It prints the moved axis
    run: cd /home/learner/lab/keyof-and-indexed-access && node valid.ts
    expect: 'moving x'
solution: |
  cd ~/lab/keyof-and-indexed-access
  cat > valid.ts <<'EOF'
  type Point = { x: number; y: number }
  function move(axis: keyof Point): string {
    return "moving " + axis
  }
  console.log(move("x"))
  EOF
  tsc --noEmit valid.ts
  node valid.ts
```
