---
id: type-parameters
title: Type parameters
summary: "A type parameter is a name that stands for a type. You write `<T>` after the name of a function, interface, type alias or class, and the compiler fills `T` in with a real type at each use. This lesson covers how you declare one, where it is in scope, when an inferred literal widens, the conventional names such as `T` and `K`, and the rule that a type parameter is only a type, erased before the code runs, so you can never use it as a value."
minutes: 24
objectives:
  - "Declare a type parameter with `<T>` and use it across a signature"
  - "Let a call infer the type argument, and tell when an inferred literal widens"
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
    note: "The same idea from the functions chapter. [[functions-as-types]] showed a first generic function, and this lesson looks at the type parameter itself, across functions, types and classes."
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: reference
    note: "How the compiler works out a type you did not write, which is also how it fills in a type parameter from the argument at a call site."
---

## A variable that holds a type

A function parameter is a name that stands for a value the caller supplies. A *type parameter* is the same idea for types, a name that stands for a type the caller supplies. You declare it in angle brackets after the function's name, and from then on you can use it anywhere a type is allowed:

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

`identity<T>` declares one type parameter, `T`. Both the parameter and the return value have type `T`, so whatever type goes in comes back out. The declaration file shows what the compiler made of each call. Neither call writes `<T>`, yet `copy` is `number[]` and `user` is `{ id: number; name: string }`, because the compiler inferred `T` from each argument. That link between what you pass and what you get back is what a type parameter is for. If `value` had one fixed type such as `unknown`, every call would return `unknown` and the link would be lost.

Node runs the same file with the types stripped out:

```console runnable
$ node idclean.ts
[ 1, 2, 3 ]
{ id: 1, name: 'Ada' }
```

At run time it is an ordinary identity function, and `<T>` adds no behavior. It only tells the compiler how the output type relates to the input type.

```quiz
id: tp-inference-wide
question: "Given `function identity<T>(value: T): T` and `const nums = [1, 2, 3]`, what type does `const copy = identity(nums)` get?"
options:
  - text: "`number[]`, because `T` is inferred from `nums`, which is `number[]`"
    correct: true
  - "`unknown[]`, because `T` is not written at the call"
  - "`any[]`, because generics erase to `any`"
  - "`T[]`, the literal text of the return type"
explain: "The compiler infers the type argument from the value passed. `nums` is `number[]`, so `T` is `number[]` and the return type is `number[]` too. The call writes nothing in angle brackets, because inference fills the type argument in."
```

## Scope and more than one parameter

A type parameter is in scope across the whole declaration that introduces it, which covers every parameter type, the return type and the body. A function can declare several, each inferred on its own, and you can give them descriptive names:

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

`wrapPair<First, Second>` declares two type parameters. `First` types the parameter `a` and the `first` property of the result, and `Second` does the same for `b` and `second`. The call `wrapPair("switchyard", 10)` infers `First` as `string` and `Second` as `number`, each from its own argument, so the result type is `{ first: string; second: number }`. The names are yours to choose, and `First` and `Second` read better here than single letters would.

The argument `"switchyard"` was inferred as `string`, not as the literal type `"switchyard"`. When a type parameter sits inside the return type, as `First` sits inside the returned object, an inferred literal widens to its general type. When the return type is the type parameter itself, as in `identity`, a literal argument keeps its literal type:

```console runnable
$ cat > literal.ts <<'EOF'
function identity<T>(value: T): T {
  return value
}
const h = identity("hi")
let l = identity("hi")
EOF

$ tsc --declaration --emitDeclarationOnly literal.ts

$ cat literal.d.ts
declare function identity<T>(value: T): T;
declare const h = "hi";
declare let l: string;
```

`T` is inferred as `"hi"`, so the `const` keeps that literal type. A declaration file writes a `const` with a literal type as `= "hi"`, which means the same as `: "hi"`. The `let` gets `string`, because a `let` can be reassigned and widens the literal itself. [[generic-constraints-and-defaults]] shows how to keep a literal even inside a return type, with a `const` type parameter.

## Conventional names

Single letters are a long-standing convention, and you will see them in most TypeScript code:

| Name | Conventional use |
|------|------------------|
| `T` | a general "type", the default first choice |
| `U`, `S` | a second and third general type |
| `K` | a key type, as in `keyof` |
| `V` | a value type |
| `E` | an element type |

The letters mean nothing special to the compiler. `T` is an ordinary identifier, and `Element` would work the same way. Use a single letter when the type is fully general and a descriptive name when it has a clear job.

## A type parameter is only a type

A type parameter exists only in the type system. It is erased before the program runs, like every other type annotation, so you can use `T` where a type goes but never as a value. You cannot read a property off it, call it or pass it where a value is expected:

```console runnable
$ cat > asvalue.ts <<'EOF'
function sizeOf<T>(value: T): number {
  return T.length
}
EOF

$ tsc --noEmit asvalue.ts
asvalue.ts(2,10): error TS2693: 'T' only refers to a type, but is being used as a value here.
```

`TS2693` says that `T` names a type but is being used as a value. `T` does not exist at run time, so there is no `.length` to read, and by the time the code runs only the parameter `value` is left. Reading `value.length` fails too, with `TS2339`, because the compiler knows nothing about an unconstrained `T`, not even that it has a `length`. A constraint such as `T extends { length: number }` tells it, and [[generic-constraints-and-defaults]] covers constraints. Because type parameters are erased, a generic costs nothing at run time.

```quiz
id: tp-erased
question: "Why does `return T.length` fail with TS2693 inside `function sizeOf<T>(value: T)`?"
options:
  - text: "`T` names a type, which is erased at run time and has no properties to read"
    correct: true
  - "`T` is only in scope in the signature, not in the function body"
  - "`T` is unconstrained, so the compiler does not know it has a `length`"
  - "`T` holds the argument's type object, and that object has no `length`"
explain: "A type parameter lives only in the type system and is erased before the code runs. You can use `T` where a type is expected but never as a value, and a constraint would not change that. A length has to come from the runtime parameter `value`, and reading it needs a constraint such as `T extends { length: number }`."
```

```mistakes
- **Adding `<T>` when one concrete type would do.** A function that only ever takes a `string` does not need a type parameter. A generic helps when the same code works over many types and must keep the caller's type.
- **Using a type parameter as a value.** `T.length`, `new T()` and `T.name` are all TS2693. A type parameter is erased, so read values off the real parameters, with a constraint that says what they have.
- **Using a row of single letters.** `<T, U, S, V>` on one function is hard to read. Name each parameter for its job, such as `Key`, `Value` or `Element`, once a letter stops being obvious.
- **Writing the type argument at every call.** The compiler reads it from the values you pass, so you rarely need to. Write an explicit `<...>` only when it cannot.
```

## Practice

```task
id: tp-two-parameters
title: A function with two type parameters
goal: |
  Work in `~/lab/generics`. Write `entry.ts` with a generic function `entry<K, V>(key: K, value: V): [K, V]` that returns the pair `[key, value]`. Call it with `"id"` and `100`, assign the result to a `const` and print it:

  ```
  [ 'id', 100 ]
  ```

  Then emit a declaration file and confirm that the compiler inferred the tuple type `[string, number]` for the result. Each type parameter was inferred from its own argument, and both literals widened because `K` and `V` sit inside the returned tuple.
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
  Still in `~/lab/generics`, write `count.ts` with a function `count<T>(value: T): number` whose body tries to return `T.length`. The compiler should reject it, because a type parameter is a type and has no value at run time.

  Run `tsc --noEmit count.ts` and confirm the error code is `TS2693`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Write `function count<T>(value: T): number { return T.length }`.'
  - 'The error is TS2693: "only refers to a type, but is being used as a value".'
  - 'The error comes from `T` being erased, so at run time there is nothing to read `length` from.'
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
