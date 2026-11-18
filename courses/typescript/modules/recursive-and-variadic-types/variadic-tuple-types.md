---
id: variadic-tuple-types
title: "Variadic tuple types"
summary: "A tuple type can spread other tuple types inside itself, so `[...A, ...B]` joins two tuples into one whose exact length and element types the compiler knows. The same spread works in a generic function's return type, and a spread may sit between fixed elements, as in `[first, ...Middle, last]`. This lesson builds a `Concat` type, a `concat` function whose return type is computed from its arguments and a `Surround` type with a spread in the middle, and it reads each result from the compiler."
minutes: 24
objectives:
  - "Spread one tuple type into another with `[...A, ...B]`"
  - "Write a `Concat<A, B>` type whose length and elements the compiler computes"
  - "Return a spread tuple from a function and keep the precise element types"
  - "Place a spread between fixed tuple elements, as in `[start, ...T, end]`"
  - "Read a computed tuple type with the assignability-error probe"
sources:
  - title: "TypeScript 4.0 release notes: Variadic Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
  - title: "TypeScript Handbook: Object Types - Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#tuple-types
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "Variadic tuple types are most useful in generic functions, where `A` and `B` are inferred from the arguments. This page is the reference for the generics that the lesson uses."
  - title: "MDN: Spread syntax (...)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
    kind: reference
    note: "The reference for the JavaScript spread in `[...a, ...b]`, the runtime side of the `concat` function. The type-level `[...A, ...B]` mirrors it."
---

## Spreading a tuple type into another

A tuple type can contain a spread of another tuple type. `[...A, ...B]` means all of `A`'s elements in order, followed by all of `B`'s. Wrap that in a generic alias, and you have a type that concatenates:

```text
type Concat<A extends readonly unknown[], B extends readonly unknown[]> = [...A, ...B]
```

The constraint `extends readonly unknown[]` says that both parameters must be array or tuple types. The `readonly` lets the alias accept `readonly` tuples as well as mutable ones. Give it two concrete tuples and read the result with the probe from earlier lessons: annotate a `const` with the computed type, assign it a `string` and read the type in the error.

```console runnable
$ mkdir -p ~/lab/recursive-and-variadic-types

$ cd ~/lab/recursive-and-variadic-types

$ cat > concat.ts <<'EOF'
type Concat<A extends readonly unknown[], B extends readonly unknown[]> = [...A, ...B]

type R = Concat<[1, 2], [3, 4]>
const bad: R = "x"
EOF

$ tsc --noEmit concat.ts
concat.ts(4,7): error TS2322: Type 'string' is not assignable to type '[1, 2, 3, 4]'.
```

`Concat<[1, 2], [3, 4]>` computed to `[1, 2, 3, 4]`, a four-element tuple in which the compiler knows every position. The spreads flattened both tuples into one. This is the type-level version of the runtime `[...a, ...b]` that you already write in JavaScript.

## The same spread in a function's return type

Put the spread in a generic function's return type, and the compiler computes the result tuple from the arguments of each call:

```console runnable
$ cat > variadic-fn.ts <<'EOF'
function concat<A extends readonly unknown[], B extends readonly unknown[]>(
  a: A,
  b: B,
): [...A, ...B] {
  return [...a, ...b]
}

const joined = concat([1, 2] as const, ["a", "b"] as const)
console.log(joined)
EOF

$ tsc --noEmit variadic-fn.ts

$ node variadic-fn.ts
[ 1, 2, 'a', 'b' ]
```

`tsc` prints nothing, and the program prints the joined array. The `as const` on each argument matters, because it makes the compiler infer the narrow tuple types `readonly [1, 2]` and `readonly ["a", "b"]` instead of the wide `number[]` and `string[]`. With those narrow types, `A` and `B` are precise, and the return type `[...A, ...B]` is the tuple `[1, 2, "a", "b"]`. The result is not `readonly`, because `[...A, ...B]` builds a new tuple type and copies only the elements of `A` and `B`. The body, `return [...a, ...b]`, is plain JavaScript spread, and the return type annotation carries the type of each element.

```quiz
id: vtt-concat
question: "With the `Concat` alias from this lesson, what does `Concat<[1, 2], [3, 4]>` evaluate to?"
options:
  - text: "The tuple type `[1, 2, 3, 4]`, because each spread inserts its elements in order"
    correct: true
  - "The union `1 | 2 | 3 | 4`, because a spread collects the element types"
  - "`number[]`, because the spread widens the elements"
  - "`[[1, 2], [3, 4]]`, because each tuple stays a single element"
explain: "`[...A, ...B]` spreads the elements of both tuples, in order, into one tuple. With `A = [1, 2]` and `B = [3, 4]`, the result is the four-element tuple `[1, 2, 3, 4]`, and the compiler knows each position."
```

## A spread between fixed elements

A spread does not have to sit at the end. It can go between fixed elements, so the tuple is "a known first element, then some middle, then a known last element". Here `Surround<T>` wraps any tuple with a fixed `true` in front and a fixed `false` behind:

```console runnable
$ cat > surround.ts <<'EOF'
type Surround<T extends readonly unknown[]> = [start: true, ...T, end: false]

type R = Surround<[1, 2, 3]>
const bad: R = "x"
EOF

$ tsc --noEmit surround.ts
surround.ts(4,7): error TS2322: Type 'string' is not assignable to type '[start: true, 1, 2, 3, end: false]'.
```

`Surround<[1, 2, 3]>` is `[true, 1, 2, 3, false]`, which is the fixed `true`, the three spread elements and the fixed `false`. The `start:` and `end:` in the error are labels, which the labeled-tuple-elements lesson covers. They name the positions and do not change the type. One rule applies to spreads: a tuple type may contain at most one variable-length element, such as `...number[]`, because the compiler has to know where the fixed elements on each side begin and end.

```quiz
id: vtt-middle-spread
question: "Which tuple type is valid?"
options:
  - text: "`[first: string, ...rest: number[], last: boolean]`, with fixed ends around one spread"
    correct: true
  - "`[...a: number[], ...b: string[]]`, with two variable-length spreads in one tuple"
  - "A tuple cannot contain a spread at all"
  - "Only a spread at the very end is allowed"
explain: "A tuple may place one variable-length spread between fixed elements, so `[first, ...rest, last]` is fine. It may not contain two variable-length spreads, because the boundary between them would be ambiguous. A spread is allowed at the start, in the middle or at the end, as long as only one has an unknown length."
```

```mistakes
- **Forgetting `as const` on the arguments.** Without it, `concat([1, 2], ["a", "b"])` infers `A = number[]` and `B = string[]`, so the result is the wide `(string | number)[]` instead of a tuple. Add `as const` when you want to keep the exact element types.
- **Leaving off the `extends readonly unknown[]` constraint.** An unconstrained `A` cannot be spread. `[...A]` fails with `TS2574: A rest element type must be an array type`, because the compiler does not know that `A` is an array. Constrain every tuple parameter that you intend to spread.
- **Trying two variable-length spreads in one tuple.** `[...number[], ...string[]]` fails with `TS1265: A rest element cannot follow another rest element`, because the point where one spread ends and the next begins is unknown. Spreads of type parameters, as in `[...A, ...B]`, are allowed, and when both turn out to be arrays, the compiler merges them, so `Concat<number[], string[]>` is `(string | number)[]`.
- **Expecting the value-level spread to carry types on its own.** `return [...a, ...b]` produces a value, and the precise tuple type comes from the `[...A, ...B]` annotation. Without the annotation, the return type widens to an array of every element type, so the call above returns `("a" | "b" | 1 | 2)[]`.
```

## Practice

```task
id: vtt-prepend
title: Build a Prepend type and function
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `prepend.ts` with a type `Prepend<Head, Tail extends readonly unknown[]> = [Head, ...Tail]` and a generic function `prepend<H, T extends readonly unknown[]>(head: H, tail: T): [H, ...T]` that returns `[head, ...tail]`. Call it as `prepend(0, [1, 2] as const)` and print the result:

  ```
  [ 0, 1, 2 ]
  ```

  The type puts one new element at the front of a tuple, and the function does the same at runtime.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The type is `[Head, ...Tail]`, one fixed element followed by the spread.'
  - 'Constrain the tail parameter with `extends readonly unknown[]` so it can be spread.'
  - 'Return `[head, ...tail]` and print the returned array with `console.log`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit prepend.ts && echo clean
    expect: clean
  - name: It spreads the tail
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q '\.\.\.tail' prepend.ts && echo ok
    expect: ok
  - name: It prints the prepended tuple
    run: cd /home/learner/lab/recursive-and-variadic-types && node prepend.ts
    expect: '[ 0, 1, 2 ]'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > prepend.ts <<'EOF'
  type Prepend<Head, Tail extends readonly unknown[]> = [Head, ...Tail]

  function prepend<H, T extends readonly unknown[]>(head: H, tail: T): [H, ...T] {
    return [head, ...tail]
  }

  const result = prepend(0, [1, 2] as const)
  console.log(result)
  EOF
  tsc --noEmit prepend.ts
  node prepend.ts
```

```task
id: vtt-concat-three
title: Concatenate three tuples at the value level
goal: |
  Still in `~/lab/recursive-and-variadic-types`, write `concat3.ts` with a function `concat3<A extends readonly unknown[], B extends readonly unknown[], C extends readonly unknown[]>(a: A, b: B, c: C): [...A, ...B, ...C]` that returns `[...a, ...b, ...c]`. Call it with `[1] as const`, `[2, 3] as const` and `[4] as const`, and print:

  ```
  [ 1, 2, 3, 4 ]
  ```

  Three spreads in one return type join three tuples end to end.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The return type is `[...A, ...B, ...C]`. Spreads of type parameters are allowed in any number, because the compiler fills in each one at the call.'
  - 'Each parameter needs its own `extends readonly unknown[]` constraint.'
  - 'Pass each argument with `as const` so the element types stay narrow.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit concat3.ts && echo clean
    expect: clean
  - name: It spreads all three tuples
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q '\.\.\.a.*\.\.\.b.*\.\.\.c' concat3.ts && echo ok
    expect: ok
  - name: It prints the joined tuple
    run: cd /home/learner/lab/recursive-and-variadic-types && node concat3.ts
    expect: '[ 1, 2, 3, 4 ]'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > concat3.ts <<'EOF'
  function concat3<
    A extends readonly unknown[],
    B extends readonly unknown[],
    C extends readonly unknown[],
  >(a: A, b: B, c: C): [...A, ...B, ...C] {
    return [...a, ...b, ...c]
  }

  const all = concat3([1] as const, [2, 3] as const, [4] as const)
  console.log(all)
  EOF
  tsc --noEmit concat3.ts
  node concat3.ts
```
