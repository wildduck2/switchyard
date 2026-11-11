---
id: type-parameters
title: Type parameters
summary: "A type parameter is a variable that stands for a type: you write `<T>` after a function, interface, alias or class name, and the compiler fills `T` in with a real type at each use. This lesson treats the type parameter as a first-class thing — how you declare one, the scope it has across a whole signature and body, the conventional names like `T` and `K`, and the rule that makes it work at all: a type parameter is only a type, erased before the code runs, so you can never use it as a value."
minutes: 24
objectives:
  - "Declare a type parameter with `<T>` and use it through a signature"
  - "Let a call infer the type argument, and read the wide type it picks"
  - "Name several type parameters with descriptive names and know their scope"
  - "Follow the conventional single-letter names `T`, `U`, `K`, `V`, `E`"
  - "Explain that a type parameter is a type only, erased at runtime"
sources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "TypeScript Handbook: Hello World of Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#hello-world-of-generics
  - title: "MDN: Array.prototype.length"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/length
resources:
  - title: "TypeScript Handbook: Generic Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#generic-functions
    kind: docs
    note: "The function-chapter view of the same idea. The module [[functions-as-types]] gave a first taste of a generic function; this lesson treats the type parameter itself, across functions, types and classes."
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: reference
    note: "How the compiler works out a type you did not write — the machinery that fills a type parameter in from the argument at a call site."
---

## A variable that holds a type

You already write functions with parameters: a parameter is a name that stands for a value the caller supplies. A **type parameter** is the same idea one level up — a name that stands for a *type* the caller supplies. You declare it in angle brackets after the name, and from then on you can use it anywhere a type is allowed:

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > idclean.ts <<'EOF'
function identity<T>(value: T): T {
  return value
}
const nums = [1, 2, 3]
const copy = identity(nums)
const user = identity({ id: 1, name: "Ada" })
console.log(copy)
console.log(user)
EOF

$ tsc --declaration --emitDeclarationOnly idclean.ts

$ cat idclean.d.ts
declare function identity<T>(value: T): T;
declare const nums: number[];
declare const copy: number[];
declare const user: {
    id: number;
    name: string;
};
```

`identity<T>` declares one type parameter, `T`. The parameter is typed `T` and the return is typed `T`, so whatever type goes in comes straight back out. Read the declaration file: you wrote `<T>` nowhere at the call site, yet `copy` is `number[]` and `user` is `{ id: number; name: string }`. The compiler **inferred** `T` from each argument — `number[]` for the array, the object shape for the object. That is the point of a type parameter: it keeps the link between what you pass and what you get, instead of flattening it to one fixed type.

It is also a real value at runtime — the types are only a compile-time overlay:

```console runnable
$ node idclean.ts
[ 1, 2, 3 ]
{ id: 1, name: 'Ada' }
```

The function is an ordinary identity function; `<T>` added no runtime behaviour at all. It only taught the compiler how the input type relates to the output type.

```quiz
id: tp-inference-wide
question: "Given `function identity<T>(value: T): T` and `const nums = [1, 2, 3]`, what type does `const copy = identity(nums)` get?"
options:
  - text: "`number[]` — `T` is inferred from `nums`, which is `number[]`"
    correct: true
  - "`unknown[]`, because `T` is not written at the call"
  - "`any[]`, because generics erase to `any`"
  - "`T[]`, the literal text of the return type"
explain: "The compiler infers the type argument from the value passed. `nums` is `number[]`, so `T` is `number[]` and the return `T` is `number[]`. Nothing is written in angle brackets at the call — inference fills it in."
```

## Scope and more than one parameter

A type parameter is in scope for the whole declaration that introduces it — every parameter type, the return type, and the body. A function can declare several, each inferred on its own, and you are free to give them descriptive names:

```console runnable
$ cat > scope.ts <<'EOF'
function wrapPair<First, Second>(a: First, b: Second): { first: First; second: Second } {
  return { first: a, second: b }
}
const w = wrapPair("switchyard", 10)
console.log(w)
EOF

$ tsc --declaration --emitDeclarationOnly scope.ts

$ cat scope.d.ts
declare function wrapPair<First, Second>(a: First, b: Second): {
    first: First;
    second: Second;
};
declare const w: {
    first: string;
    second: number;
};
```

`wrapPair<First, Second>` declares two type parameters. `First` is used in the parameter `a` and in the return; `Second` in `b` and in the return. The call `wrapPair("switchyard", 10)` infers `First` as `string` and `Second` as `number`, independently, and the result type is `{ first: string; second: number }`. The names are yours to choose — `First` and `Second` read better here than single letters.

## Conventional names

Short single letters are a long-standing convention, and you will read them everywhere:

| Name | Conventional use |
|------|------------------|
| `T` | a general "type", the default first choice |
| `U`, `S` | a second and third general type |
| `K` | a key type, as in `keyof` |
| `V` | a value type |
| `E` | an element type |

They carry no special meaning to the compiler — `T` is just an identifier, and `Element` would work identically. Use a single letter when the type is truly general, and a descriptive name when it has a clear job. Clarity wins over tradition.

## A type parameter is only a type

This is the rule that makes generics possible: a type parameter exists only in the type system. It is erased before the program runs, exactly like every other type annotation. So you can use `T` in a type position, but never as a *value* — you cannot read a property off it, call it, or pass it anywhere a value is expected:

```console runnable
$ cat > asvalue.ts <<'EOF'
function sizeOf<T>(value: T): number {
  return T.length
}
EOF

$ tsc --noEmit asvalue.ts
asvalue.ts(2,10): error TS2693: 'T' only refers to a type, but is being used as a value here.
```

`TS2693` is the compiler stopping you from treating a type as a value. `T` has no `.length`, no runtime existence at all — by the time the code runs, `T` is gone and only the plain parameter `value` remains. If you want the length of the argument, read it off `value`, which *is* a value. This erasure is why a generic adds no runtime cost: it is pure compile-time bookkeeping that disappears in the output.

```quiz
id: tp-erased
question: "Why does `return T.length` fail with TS2693 inside `function sizeOf<T>(value: T)`?"
options:
  - text: "`T` is a type, not a value — it is erased at runtime and has no properties to read"
    correct: true
  - "`T` has a `.length` but it is private"
  - "You must write `T().length` to call it"
  - "`length` is spelled wrong for type parameters"
explain: "A type parameter lives only in the type system and is erased before the code runs. You can use `T` where a type is expected, but never as a value. To read a length, use the runtime parameter `value`, not the type `T`."
```

```mistakes
- **Reaching for `<T>` when one concrete type would do.** A function that only ever takes a `string` does not need a type parameter. Generics earn their keep when the *same* code works over many types and must keep the caller's type.
- **Using a type parameter as a value.** `T.length`, `new T()`, `T.name` — all TS2693. A type parameter is erased; read values off the real parameters instead.
- **Over-naming with single letters.** `<T, U, S, V>` on one function is hard to read. Name a parameter for its job — `Key`, `Value`, `Element` — when a letter stops being obvious.
- **Expecting inference to need a hint.** You rarely write the type argument. The compiler reads it from the values you pass; only reach for explicit `<...>` when it cannot.
```

## Practice

```task
id: tp-two-parameters
title: A function with two type parameters
goal: |
  Work in `~/lab/generics`. Write `entry.ts` with a generic function `entry<K, V>(key: K, value: V): [K, V]` that returns the pair `[key, value]`. Call it with `"id"` and `100`, assign the result to a `const`, and print it:

  ```
  [ 'id', 100 ]
  ```

  Then emit a declaration file and confirm the compiler inferred the tuple type `[string, number]` for the result — proof both type parameters resolved independently.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Declare both parameters: `function entry<K, V>(key: K, value: V): [K, V]`.'
  - 'Return `[key, value]`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly entry.ts` and read `entry.d.ts`.'
checks:
  - name: The pair prints
    run: cd /home/learner/lab/generics && node entry.ts
    expect: "[ 'id', 100 ]"
  - name: Both type parameters were inferred into the tuple type
    run: cd /home/learner/lab/generics && tsc --declaration --emitDeclarationOnly entry.ts && grep -q '\[string, number\]' entry.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generics
  cat > entry.ts <<'EOF'
  function entry<K, V>(key: K, value: V): [K, V] {
    return [key, value]
  }
  const e = entry("id", 100)
  console.log(e)
  EOF
  node entry.ts
  tsc --declaration --emitDeclarationOnly entry.ts
  cat entry.d.ts
```

```task
id: tp-type-only
title: Prove a type parameter has no runtime value
goal: |
  Still in `~/lab/generics`, write `count.ts` with a function `count<T>(value: T): number` whose body tries to return `T.length`. Confirm the compiler rejects it — a type parameter is a type, not a value.

  Run `tsc --noEmit count.ts` and confirm the error code is `TS2693`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Write `function count<T>(value: T): number { return T.length }`.'
  - 'The error is TS2693 — "only refers to a type, but is being used as a value".'
  - 'The point is that `T` is erased and has no properties.'
checks:
  - name: Using the type parameter as a value is rejected
    run: cd /home/learner/lab/generics && tsc --noEmit count.ts 2>&1 | grep -q 'TS2693' && echo caught
    expect: caught
solution: |
  cd ~/lab/generics
  cat > count.ts <<'EOF'
  function count<T>(value: T): number {
    return T.length
  }
  EOF
  tsc --noEmit count.ts
```
