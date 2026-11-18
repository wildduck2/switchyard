---
id: generic-functions-intro
title: Generic functions
summary: "A function that returns the first element of an array works the same for numbers, strings or anything else. If you type its parameter `unknown[]`, though, the result is `unknown` and the caller loses the element type. A generic function fixes this. You give it a type parameter `<T>` that stands for a type the caller supplies, link the parameter and the return type through it and let the compiler infer `T` from the argument at each call. This lesson writes a generic function, reads the type that inference fills in, uses two type parameters, sets one explicitly and shows the error when an explicit type argument conflicts with the value."
minutes: 24
objectives:
  - "Declare a type parameter `<T>` on a function and use it in the signature"
  - "Let the compiler infer the type argument from the value passed"
  - "Read the specific type a generic call returns in a declaration file"
  - "Write a function generic over two type parameters"
  - "Supply a type argument explicitly, and read the error when it conflicts"
sources:
  - title: "TypeScript Handbook: Generic Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-functions
  - title: "TypeScript Handbook: Inference in Generic Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#working-with-generic-type-variables
  - title: "MDN: Array.prototype.at()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/at
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The full generics chapter. This lesson is a first look. [[generics]] covers generic types, classes and defaults, and [[generic-constraints-and-defaults]] adds constraints."
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: reference
    note: "How the compiler works out a type you did not write, the same machinery that fills in a generic's type argument from the value at the call site."
---

## One function, any element type

Say you want a function that returns the first element of an array. You could type the parameter `unknown[]`, but then the return is `unknown`, and the caller must narrow it before use. The function has thrown away the one thing it knew about the elements. What you want is to say that the element type, whatever it is, comes back out. That is a *type parameter*, a name written in angle brackets after the function name that stands for a type the caller will supply.

```console runnable
$ mkdir -p ~/lab/functions-as-types/generics

$ cd ~/lab/functions-as-types/generics

$ cat > first.ts <<'EOF'
function first<T>(xs: T[]): T | undefined {
  return xs[0]
}
const n = first([10, 20, 30])
const s = first(["a", "b"])
console.log(n)
console.log(s)
EOF

$ tsc --declaration --emitDeclarationOnly first.ts

$ cat first.d.ts
declare function first<T>(xs: T[]): T | undefined;
declare const n: number | undefined;
declare const s: string | undefined;
```

`first<T>` declares one type parameter, `T`. The parameter is `T[]` and the return is `T | undefined`, so the element type flows through. The `| undefined` is honest, because an empty array has no first element. Now read the declaration file. `n` is `number | undefined` and `s` is `string | undefined`. You wrote `<T>` nowhere at the call site, yet the compiler filled it in, `number` for the array of numbers and `string` for the array of strings. That filling-in is *inference*, where `T` is read from the type of the argument.

```quiz
id: gf-inference
question: "In `const n = first([10, 20, 30])` where `first<T>(xs: T[]): T | undefined`, how does `T` become `number`?"
options:
  - text: "The compiler infers `T` from the argument, because `[10, 20, 30]` is `number[]` and the parameter is `T[]`"
    correct: true
  - "`T` defaults to `number`, because a type parameter with no default starts as `number`"
  - "You must write `first<number>`, because a generic call without a type argument is an error"
  - "`T` becomes `any`, because a type parameter that is not annotated is implicitly `any`"
explain: "When you do not state a type argument, it is inferred from the value passed. The array is `number[]`, so `T` is `number` and the return is `number | undefined`. You can still write `first<number>`, but inference usually makes that unnecessary."
```

## Two type parameters

A function can take more than one type parameter, each inferred independently. A `pair` that bundles two values keeps both their types:

```console runnable
$ cat > pair.ts <<'EOF'
function pair<A, B>(a: A, b: B): [A, B] {
  return [a, b]
}
const p = pair("id", 42)
console.log(p)
const forced = pair<string, number>("x", 1)
console.log(forced)
EOF

$ tsc --declaration --emitDeclarationOnly pair.ts

$ cat pair.d.ts
declare function pair<A, B>(a: A, b: B): [A, B];
declare const p: [string, number];
declare const forced: [string, number];
```

`pair<A, B>` has two type parameters. The call `pair("id", 42)` infers `A` as `string` and `B` as `number`, so `p` is the tuple `[string, number]`. The second call shows the other option. `pair<string, number>("x", 1)` supplies the type arguments explicitly, in angle brackets at the call site. You rarely need that, because inference handles most calls, but it is there for the cases inference cannot see, and the result reads as `[string, number]` too.

## When an explicit type argument conflicts

Supplying a type argument explicitly also means you can get it wrong, and then the value no longer fits. The compiler checks the value against the type you named:

```console runnable
$ cat > forced.ts <<'EOF'
function identity<T>(x: T): T {
  return x
}
const wrong = identity<number>("duck")
EOF

$ tsc --noEmit forced.ts
forced.ts(4,32): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

By writing `identity<number>`, you told the compiler that `T` is `number`, so the parameter `x` is now `number`. Passing `"duck"` then fails with `TS2345`, the argument-mismatch error, because a string is not a number. Without `<number>`, inference would have made `T` the literal type `"duck"` and accepted the call. The explicit `<number>` overrode that and created the conflict. Let inference do the work unless you have a reason to override it, and when you do override it, the value still has to match.

This is only a first look at generics. [[generics]] goes further, with generic interfaces, classes and type parameter defaults. Constraining `T` so it must have certain members opens the next part of the course, in [[generic-constraints-and-defaults]].

```mistakes
- **Typing the parameter `unknown[]` or `any[]` instead of `T[]`.** That discards the element type. With `unknown[]` the caller gets `unknown` and has to narrow it, and with `any[]` the caller gets `any` and loses all checking. A type parameter carries the element type through.
- **Writing the type argument when inference already has it.** `first<number>([1, 2])` repeats what the array already tells the compiler. Let it infer, and write `<...>` only when it cannot.
- **Overriding inference with a conflicting type.** `identity<number>("duck")` is a `TS2345` error. An explicit type argument does not work like an `as` assertion, and the value is still checked against the type you named.
- **Expecting `T` to exist at runtime.** Type parameters are erased like every other type, so the body cannot check what `T` is at runtime or branch on it. A generic is only a relationship between types at compile time.
```

## Practice

```task
id: gf-last
title: A generic last-element function
goal: |
  Work in `~/lab/functions-as-types/generics`. Write `last.ts` with a generic function `last<T>(xs: T[]): T | undefined` that returns the final element of an array. Call it once with `[1, 2, 3]` and once with `["a", "b", "c"]`, and print each result:

  ```
  3
  c
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/generics
hints:
  - 'Declare the type parameter: `function last<T>(xs: T[]): T | undefined`.'
  - 'Return the last element with `xs[xs.length - 1]`.'
  - 'Assign each result to a `const` so the declaration file shows the inferred type.'
checks:
  - name: The generic returns the last element of each array
    run: cd /home/learner/lab/functions-as-types/generics && node last.ts
    expect: |
      3
      c
  - name: Inference fills the type parameter per call
    run: cd /home/learner/lab/functions-as-types/generics && tsc --declaration --emitDeclarationOnly last.ts && grep -q 'number | undefined' last.d.ts && grep -q 'string | undefined' last.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions-as-types/generics
  cat > last.ts <<'EOF'
  function last<T>(xs: T[]): T | undefined {
    return xs[xs.length - 1]
  }
  const n = last([1, 2, 3])
  const s = last(["a", "b", "c"])
  console.log(n)
  console.log(s)
  EOF
  node last.ts
  tsc --declaration --emitDeclarationOnly last.ts
```

```task
id: gf-explicit-conflict
title: Watch an explicit type argument conflict
goal: |
  Still in `~/lab/functions-as-types/generics`, write `conflict.ts` with a generic `wrap<T>(x: T): T[]` that returns `[x]`. Then add a line that calls it with an explicit type argument that conflicts with the value, `wrap<number>("nope")`. Confirm the compiler rejects it.

  Run `tsc --noEmit conflict.ts` and confirm the error is `TS2345`, because a string is not the `number` you named.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/generics
hints:
  - 'Define `function wrap<T>(x: T): T[] { return [x] }`.'
  - 'Force the type argument wrong: `wrap<number>("nope")`.'
  - 'The error code is `TS2345`.'
checks:
  - name: The conflicting explicit type argument is rejected
    run: cd /home/learner/lab/functions-as-types/generics && tsc --noEmit conflict.ts 2>&1 | grep -q 'TS2345' && echo caught
    expect: caught
solution: |
  cd ~/lab/functions-as-types/generics
  cat > conflict.ts <<'EOF'
  function wrap<T>(x: T): T[] {
    return [x]
  }
  const bad = wrap<number>("nope")
  EOF
  tsc --noEmit conflict.ts
```
