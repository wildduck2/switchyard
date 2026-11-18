---
id: the-keyof-operator
title: "The keyof operator"
summary: "The `keyof` operator takes a type and gives the union of its keys as string literal types, so `keyof { x: number; y: number }` is `\"x\" | \"y\"`. It turns a type into the set of names you may index it by, and it is what lets a generic `get(obj, key)` reject a key the object does not have. This lesson applies `keyof` to object types, reads the union it produces and shows how the compiler prints it. The keys of a named type print as `keyof User`, and the members appear only when `keyof` is applied to a shape written inline."
minutes: 22
objectives:
  - "Get the union of a type's keys with `keyof`"
  - "Read the key union the compiler prints and know that it is sorted"
  - "Make the compiler list the members instead of printing `keyof User`"
  - "Know what `keyof any` is and why it includes `number` and `symbol`"
  - "Tell a type's keys apart from the runtime strings `Object.keys` returns"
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
    note: "`keyof` is most useful inside a generic, where `K extends keyof T` ties a key parameter to a type parameter. [[generics]] covers the background, and this lesson only produces the key union itself."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The object types and unions `keyof` operates on. If the union-of-literals result is unfamiliar, this is the chapter that introduces literal types and unions."
---

## A type's keys as a union

Every object type has a set of property names. The `keyof` operator turns that set into a type, the union of the keys as string literal types. The keys of `{ x: number; y: number }` become the type `"x" | "y"`, and a value of that type can be the string `"x"` or the string `"y"` and nothing else.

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

The compiler expected `"x" | "y"` and got `"z"`, so it reported `TS2322`, and the message shows the exact union `keyof` built. The keys are string literals joined by `|`, so a value typed `keyof { x: number; y: number }` must be one of those two strings, and the compiler checks that before the code runs.

```quiz
id: keyof-what
question: "What is `keyof { a: number; b: string }`?"
options:
  - text: "`\"a\" | \"b\"`, the union of the keys as string literals"
    correct: true
  - "`number | string`, the union of the value types"
  - "`{ a: number; b: string }`, the type unchanged"
  - "`string[]`, an array of key names"
explain: "`keyof` produces the union of a type's keys, each as a string literal type. The value types come from an indexed access such as `T[K]`, which the next lesson covers."
```

## The keys come back sorted

With more keys the result is still a union of string literals, but look at the order. The keys are written in one order and the compiler prints them in another:

```console runnable
$ cat > sorted.ts <<'EOF'
const probe: keyof { id: number; name: string; admin: boolean } = "email"
EOF

$ tsc --noEmit sorted.ts
sorted.ts(1,7): error TS2322: Type '"email"' is not assignable to type '"admin" | "id" | "name"'.
```

The type was written `id`, `name`, `admin`, but the union prints as `"admin" | "id" | "name"`, in alphabetical order. The compiler sorts a union of string literal keys when it displays it, so the order means nothing. `keyof` is a set of names, and a set has no order of its own.

## keyof of a named type prints as a name

When `keyof` is applied to a named type, the compiler prints `keyof` and the name instead of listing the keys, which keeps messages short:

```console runnable
$ cat > named.ts <<'EOF'
type User = { id: number; name: string; admin: boolean }
type UserKey = keyof User
const k: UserKey = "email"
EOF

$ tsc --noEmit named.ts
named.ts(3,7): error TS2322: Type '"email"' is not assignable to type 'keyof User'.
```

It is the same mistake, but this time the message says `keyof User` and not `"admin" | "id" | "name"`. The union is the same, and the compiler printed the shorter form. The alias name `UserKey` does not appear either, because the compiler prints the union in the form it was built from, `keyof User`. When an error says `keyof Something`, read it as the keys of that type. To make the compiler list the members, apply `keyof` to the shape written inline, as the first two examples did.

## keyof any and the symbol key

Object keys are not only strings. A key can be a `symbol`, and TypeScript also tracks `number` keys, such as array indexes, even though JavaScript turns them into strings. The widest possible key type is `keyof any`:

```console runnable
$ cat > anykey.ts <<'EOF'
const wrong: keyof any = true
EOF

$ tsc --noEmit anykey.ts
anykey.ts(1,7): error TS2322: Type 'boolean' is not assignable to type 'string | number | symbol'.
```

`keyof any` is `string | number | symbol`, the three kinds of value TypeScript accepts as a property key, and the standard library names this union `PropertyKey`. Most object types you write have only string keys, so their `keyof` is a union of string literals. When you see `string | number | symbol`, it is the `keyof` of a type too loose to list its keys.

```quiz
id: keyof-any
question: "What is `keyof any`?"
options:
  - text: "`string | number | symbol`, the three kinds of value usable as a property key"
    correct: true
  - "`string`, because keys are always strings"
  - "`never`, because `any` has no keys"
  - "`unknown`, because an `any` value could be anything"
explain: "A property key can be a string, a number or a symbol, so `keyof any` is the union of all three. A specific object type narrows this to its own keys."
```

## keyof is not Object.keys

The names are similar, but the two are different things. `keyof T` is a compile-time type, the exact set of a type's keys. `Object.keys(obj)` is a runtime function that returns an array, and TypeScript types that array as `string[]`, not `(keyof T)[]`. The two do not line up:

```console runnable
$ cat > runtime.ts <<'EOF'
type User = { id: number; name: string }
const u: User = { id: 1, name: "Ada" }
const first: keyof User = Object.keys(u)[0]
EOF

$ tsc --noEmit runtime.ts
runtime.ts(3,7): error TS2322: Type 'string' is not assignable to type 'keyof User'.
```

`Object.keys(u)[0]` is a plain `string`, and a plain `string` is wider than `keyof User`, so the assignment is rejected. This is deliberate. An object at runtime can carry extra keys that its type never declared, so the standard library does not promise that `Object.keys` returns only the declared keys. When you need typed keys, a type assertion or a typed helper can give them to you, but either one makes the promise the standard library refused to make.

```mistakes
- **Thinking `keyof T` gives the value types.** It gives the keys. `keyof { a: number }` is `"a"`, not `number`. The value types come from an indexed access, `T["a"]`, which the next lesson covers.
- **Reading meaning into the key order.** The compiler sorts the union alphabetically when it prints it. The order the properties were written in is not kept, because `keyof` is a set of names with no order.
- **Expecting `keyof` of a named type to print its members.** The compiler prints `keyof User` to keep the message short. Apply `keyof` to the shape inline when you want to see the literal union.
- **Assuming `Object.keys(obj)` is `(keyof T)[]`.** It is typed `string[]`, because an object can hold keys beyond those its type declares. The two are not interchangeable.
```

## Practice

```task
id: keyof-build-union
title: Read the key union of a type
goal: |
  Work in `~/lab/keyof-and-indexed-access`. Write `shape.ts` with a type `Config = { host: string; port: number; secure: boolean }`. Then add a line that applies `keyof` to the same shape written inline and assigns a key the shape does not have, `const k: keyof { host: string; port: number; secure: boolean } = "timeout"`.

  Run `tsc --noEmit shape.ts` and confirm that the error prints the whole key union, sorted:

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
  Still in `~/lab/keyof-and-indexed-access`, write `valid.ts` with a type `Point = { x: number; y: number }` and a function `move(axis: keyof Point): string` that returns `"moving " + axis`. Call it with a real key and print the result. A wrong key such as `move("z")` fails to compile, so leave any such call out of the final file.

  Running it must print exactly:

  ```
  moving x
  ```

  And `tsc --noEmit valid.ts` must be clean.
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
