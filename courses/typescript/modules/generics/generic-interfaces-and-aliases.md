---
id: generic-interfaces-and-aliases
title: Generic interfaces and aliases
summary: "A type parameter is not only for functions — an interface or a type alias can take one too, so a single declaration describes a family of shapes. A `Box<T>` holds a value of whatever type you name; a `Pair<A, B>` is a tuple of two; a `Result<T>` is a success carrying a `T` or a failure carrying a message. This lesson writes generic interfaces and generic aliases, reads them back in a declaration file, and meets the error you get when you use a generic type but forget to supply its argument."
minutes: 23
objectives:
  - "Declare a generic interface like `Box<T>` and use it with a type argument"
  - "Declare a generic type alias like `Pair<A, B>` or a generic union"
  - "Supply the type argument when you refer to a generic type"
  - "Read a generic type back in an emitted declaration file"
  - "Recognise the TS2314 error when a type argument is missing"
sources:
  - title: "TypeScript Handbook: Generic Types"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-types
  - title: "TypeScript Handbook: Generic Classes and interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#generic-object-types
  - title: "MDN: Array destructuring"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Destructuring#array_destructuring
resources:
  - title: "TypeScript Handbook: Type aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
    kind: docs
    note: "Aliases and interfaces compared in [[type-aliases-vs-interfaces]]; here both simply gain a type parameter. An alias can name a generic union or tuple an interface cannot."
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "The generics chapter in full. This lesson is the object-and-alias side; the function side was [[functions-as-types]] and the previous lesson."
---

## An interface over any value type

An interface describes the shape of an object. Add a type parameter and it describes a *family* of shapes, one for each type you plug in. The classic example is a box that holds a single value:

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > box.ts <<'EOF'
interface Box<T> {
  value: T
  get(): T
}

const numBox: Box<number> = {
  value: 7,
  get() {
    return this.value
  },
}

const strBox: Box<string> = {
  value: "duck",
  get() {
    return this.value
  },
}

console.log(numBox.get())
console.log(strBox.get())
EOF

$ tsc --declaration --emitDeclarationOnly box.ts

$ cat box.d.ts
interface Box<T> {
    value: T;
    get(): T;
}
declare const numBox: Box<number>;
declare const strBox: Box<string>;
```

`Box<T>` is one interface that works for any `T`. When you *use* it you supply the argument: `Box<number>` is the box whose `value` is a `number` and whose `get()` returns a `number`; `Box<string>` is the string version. The two uses share one declaration but are checked as distinct types — assign a string to `numBox.value` and the compiler complains. Run it to confirm the runtime is ordinary objects:

```console runnable
$ node box.ts
7
duck
```

## A generic alias: tuples and unions

A type alias takes a type parameter the same way, and because an alias can name *any* type — not just an object — a generic alias can describe a tuple or a union that an interface cannot. Here are two: a `Pair` tuple and a `Result` union that is either a success carrying a value or a failure carrying a message:

```console runnable
$ cat > alias.ts <<'EOF'
type Pair<A, B> = [A, B]

type ApiResult<T> =
  | { ok: true; data: T }
  | { ok: false; error: string }

const coord: Pair<number, number> = [12, 48]

const userResult: ApiResult<{ id: number }> = { ok: true, data: { id: 1 } }
const failed: ApiResult<{ id: number }> = { ok: false, error: "not found" }

console.log(coord)
console.log(userResult)
console.log(failed)
EOF

$ node alias.ts
[ 12, 48 ]
{ ok: true, data: { id: 1 } }
{ ok: false, error: 'not found' }
```

`Pair<A, B>` names the tuple type `[A, B]` — two type parameters, filled in as `Pair<number, number>`. `ApiResult<T>` names a union whose success branch carries a `T`; `ApiResult<{ id: number }>` is a result that, when `ok`, holds a `{ id: number }`. This is the shape of almost every typed API wrapper you will write, and it is a generic alias because the payload type changes from call to call.

```quiz
id: gia-alias-union
question: "Why is `type ApiResult<T> = { ok: true; data: T } | { ok: false; error: string }` written as an alias rather than an interface?"
options:
  - text: "An interface can only describe an object shape; an alias can name a union, which this is"
    correct: true
  - "Interfaces cannot take type parameters"
  - "Aliases are faster to compile"
  - "An interface cannot contain a boolean property"
explain: "Interfaces describe object shapes. A union of two object types is not itself an object shape, so it must be a type alias. Both interfaces and aliases can be generic; the difference here is what each can name."
```

## Use a generic type, supply its argument

When you refer to a generic type, you normally have to give it a type argument. Leaving it off is an error, because the compiler does not know what the members should be:

```console runnable
$ cat > requiresarg.ts <<'EOF'
interface Box<T> {
  value: T
}

const bad: Box = { value: 1 }
EOF

$ tsc --noEmit requiresarg.ts
requiresarg.ts(5,12): error TS2314: Generic type 'Box<T>' requires 1 type argument(s).
```

`TS2314` is the "you forgot the type argument" error: `Box` on its own is incomplete, and the fix is to write `Box<number>` (or whatever the value is). The exception is a type parameter with a *default*, which lets you omit the argument — the subject of a later lesson in this module. Until a type has a default, name its argument every time you use it.

```quiz
id: gia-requires-arg
question: "`const bad: Box = { value: 1 }` where `interface Box<T>` gives TS2314. What fixes it?"
options:
  - text: "Supply the type argument: `const bad: Box<number> = { value: 1 }`"
    correct: true
  - "Remove the `<T>` from the interface"
  - "Add `as any` to the value"
  - "Rename `bad` to match the interface"
explain: "A generic type needs its argument when you use it, unless the parameter has a default. `Box<number>` tells the compiler the `value` is a number. TS2314 means exactly that argument is missing."
```

```mistakes
- **Referring to a generic type with no argument.** `Box`, `Pair`, `ApiResult` alone are TS2314. Write `Box<number>`, `Pair<string, number>` — the argument is part of using the type.
- **Reaching for an interface to name a union.** A union or tuple is not an object shape, so it has to be a type alias. Use an interface for an object, an alias for the rest.
- **Confusing declaring with using.** `interface Box<T>` *declares* the parameter; `Box<number>` *supplies* it. The `<T>` on the declaration is a placeholder; the `<number>` at the use is the real type.
- **Forgetting the payload type can be generic too.** A `Result` with a fixed `data` of `unknown` throws away the type. Make the payload a type parameter so each result remembers what it carries.
```

## Practice

```task
id: gia-boxize
title: A factory returning a generic interface
goal: |
  Work in `~/lab/generics`. Write `boxize.ts` with an `interface Box<T> { value: T }` and a function `boxize<T>(value: T): Box<T>` that returns `{ value }`. Call it with `42`, assign to a `const`, and print the box's value:

  ```
  42
  ```

  Then emit a declaration file and confirm the result is typed `Box<number>` — the type parameter flowed from the argument into the interface.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Return the object with shorthand: `return { value }`.'
  - 'The return type is `Box<T>`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly boxize.ts` and read the `.d.ts`.'
checks:
  - name: The box value prints
    run: cd /home/learner/lab/generics && node boxize.ts
    expect: '42'
  - name: The result is typed with the generic interface
    run: cd /home/learner/lab/generics && tsc --declaration --emitDeclarationOnly boxize.ts && grep -q 'Box<number>' boxize.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generics
  cat > boxize.ts <<'EOF'
  interface Box<T> {
    value: T
  }

  function boxize<T>(value: T): Box<T> {
    return { value }
  }

  const b = boxize(42)
  console.log(b.value)
  EOF
  node boxize.ts
  tsc --declaration --emitDeclarationOnly boxize.ts
  cat boxize.d.ts
```

```task
id: gia-result-alias
title: A generic result alias
goal: |
  Still in `~/lab/generics`, write `result.ts` with a generic alias `Result<T>` that is either `{ ok: true; value: T }` or `{ ok: false; reason: string }`, and a helper `ok<T>(value: T): Result<T>` returning `{ ok: true, value }`. Call `ok([1, 2, 3])` and print the result:

  ```
  { ok: true, value: [ 1, 2, 3 ] }
  ```
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'The alias is a union of two object types.'
  - 'In `ok`, use shorthand `{ ok: true, value }`.'
  - 'The return type is `Result<T>`.'
checks:
  - name: The success result prints with its payload
    run: cd /home/learner/lab/generics && node result.ts
    expect: '{ ok: true, value: [ 1, 2, 3 ] }'
  - name: The helper returns the generic alias
    run: cd /home/learner/lab/generics && tsc --declaration --emitDeclarationOnly result.ts && grep -q 'Result<number\[\]>' result.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generics
  cat > result.ts <<'EOF'
  type Result<T> =
    | { ok: true; value: T }
    | { ok: false; reason: string }

  function ok<T>(value: T): Result<T> {
    return { ok: true, value }
  }

  const r = ok([1, 2, 3])
  console.log(r)
  EOF
  node result.ts
  tsc --declaration --emitDeclarationOnly result.ts
  cat result.d.ts
```
