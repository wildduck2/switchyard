---
id: multiple-and-recursive-infer
title: "Multiple and recursive infer"
summary: "One conditional can hold more than one `infer`, and a conditional can refer to itself. Use the same `infer` name in two places and the compiler combines the matches: a union when the positions are covariant and an intersection when they are contravariant. Have the true branch refer back to the alias and the type recurses, walking a nested type one layer at a time until a base case stops it. This lesson captures from two positions at once, reads the union and intersection rule from real errors and builds recursive conditionals that unwrap nested promises and flatten nested arrays."
minutes: 26
objectives:
  - "Capture from two positions in one conditional"
  - "Get a union when a repeated `infer` name is in covariant positions"
  - "Get an intersection when a repeated `infer` name is in contravariant positions"
  - "Write a recursive conditional that refers back to its own alias"
  - "Give a recursive conditional a base case so it terminates"
sources:
  - title: "TypeScript Handbook: Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
  - title: "TypeScript Handbook: Recursive Conditional Types (4.1)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#recursive-conditional-types
resources:
  - title: "TypeScript Handbook: The Awaited type and Promise improvements (4.5)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html#the-awaited-type-and-promise-improvements
    kind: reference
    note: "The standard library's `Awaited<T>` unwraps nested promises recursively, and this lesson builds a simpler version of it. The release note explains why it recurses and which edge cases it handles."
  - title: "MDN: Array.prototype.flat"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/flat
    kind: docs
    note: "The runtime method that flattens nested arrays, by one level by default and by every level with `flat(Infinity)`. The recursive `Flatten<T>` type computes the element type of a fully flattened array."
---

## Two captures, one name

A single conditional can contain several `infer` declarations, and two of them can use the same name. The compiler then has to combine the two matches into one type, and the rule it uses depends on where the captures sit. Start with two covariant positions, the values of two properties of an object:

```console runnable
$ mkdir -p ~/lab/infer-and-inference

$ cd ~/lab/infer-and-inference

$ cat > covary.ts <<'EOF'
type BothValues<T> = T extends { a: infer U; b: infer U } ? U : never
const x: BothValues<{ a: string; b: number }> = true
EOF

$ tsc --noEmit covary.ts
covary.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
```

The same name `U` is captured from both `a` and `b`. Property values are covariant positions, the positions you read from, so the compiler takes the union: `BothValues<{ a: string; b: number }>` is `string | number`. A value read from either property is a `string` or a `number`, and the union describes both.

## The contravariant case gives an intersection

Now put the repeated name in a contravariant position, a function parameter. In a parameter, the direction of assignability flips: a function that accepts a wider type can stand in for one that accepts a narrower type. Capture from two parameter positions and the compiler takes the intersection instead:

```console runnable
$ cat > contra.ts <<'EOF'
type ParamBoth<T> = T extends { f: (x: infer U) => void; g: (x: infer U) => void } ? U : never
const x: ParamBoth<{ f: (x: { a: 1 }) => void; g: (x: { b: 2 }) => void }> = {}
EOF

$ tsc --noEmit contra.ts
contra.ts(2,7): error TS2322: Type '{}' is not assignable to type '{ a: 1; } & { b: 2; }'.
  Property 'a' is missing in type '{}' but required in type '{ a: 1; }'.
```

Here `U` is captured from the parameter of `f` and the parameter of `g`, and the result is the intersection `{ a: 1; } & { b: 2; }`. That is the type of a value that satisfies both parameter types at once, and only such a value can be passed safely to both functions. The empty object fits neither, so the error prints the combined type. The rule to remember is that a repeated `infer` name gives a union in covariant positions and an intersection in contravariant positions. In each case, the result is the type that is safe in that position.

```quiz
id: multi-variance
question: "In `T extends { a: infer U; b: infer U } ? U : never` applied to `{ a: string; b: boolean }`, what is `U`?"
options:
  - text: "`string | boolean`, because covariant positions combine as a union"
    correct: true
  - "`string & boolean`, which is `never`"
  - "`string`, because the first capture wins"
  - "`unknown`, because the two captures conflict"
explain: "Object property values are covariant positions, so a repeated `infer` name combines its captures as a union. The intersection rule applies only to contravariant positions, such as function parameters."
```

## A conditional that calls itself

The true branch of a conditional can refer back to the alias it belongs to. That makes the type recursive: it handles one layer and passes the rest to itself. A common case is unwrapping a promise through every layer, however deep it goes:

```console runnable
$ cat > deep.ts <<'EOF'
type DeepAwait<T> = T extends Promise<infer V> ? DeepAwait<V> : T
const a: DeepAwait<Promise<Promise<Promise<number>>>> = "x"
EOF

$ tsc --noEmit deep.ts
deep.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

`DeepAwait` matched the outer `Promise`, captured the inner type and applied itself to it. It did that three times, until the type was no longer a promise and the false branch returned it. `DeepAwait<Promise<Promise<Promise<number>>>>` is `number`, the type at the bottom. A single-layer `T extends Promise<infer V> ? V : T` would have stopped at `Promise<Promise<number>>`, and the self-reference is what gets through every layer. This is a simpler version of the standard library's `Awaited<T>`.

The same shape flattens nested arrays. The true branch captures the element type and recurses on it, so the result is the element type that a fully flattened array would hold:

```console runnable
$ cat > flat.ts <<'EOF'
type Flatten<T> = T extends readonly (infer E)[] ? Flatten<E> : T
const a: Flatten<number[][][]> = "x"
const b: Flatten<string[]> = 1
EOF

$ tsc --noEmit flat.ts
flat.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
flat.ts(3,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`Flatten<number[][][]>` is `number`, with three array layers removed, and `Flatten<string[]>` is `string`, with one layer removed. The base case is built in: as soon as `T` is not an array, the match fails, and the false branch returns `T`, which stops the recursion. A recursive conditional needs such a base case. Here the failed match is the base case.

The type that the recursion computes is an ordinary type, so you can annotate a value with it and run the program:

```console runnable
$ cat > leaf.ts <<'EOF'
type Flatten<T> = T extends readonly (infer E)[] ? Flatten<E> : T
const leaf: Flatten<number[][][]> = 42
console.log(leaf)
console.log(typeof leaf)
EOF

$ node leaf.ts
42
number
```

`Flatten<number[][][]>` resolved to `number`, and `typeof` confirms that `42` is a `number` at runtime. The type went down three layers at compile time to name the type that the value has.

```quiz
id: multi-recursion-base
question: "Why does `type Flatten<T> = T extends readonly (infer E)[] ? Flatten<E> : T` terminate?"
options:
  - text: "When `T` is not an array, the match fails, and the false branch returns `T` without recursing"
    correct: true
  - "The compiler caps recursion at three levels"
  - "`infer E` can be used only once"
  - "It does not terminate, and the compiler rejects it"
explain: "The false branch is the base case. As soon as `T` stops being an array, the conditional returns `T` and does not reach the self-reference again. A recursive conditional needs a branch like this that ends the recursion."
```

```mistakes
- **Expecting a repeated `infer` name to always give a union.** It gives a union in covariant positions and an intersection in contravariant ones, such as function parameters. The position decides, not the keyword.
- **Writing a recursive conditional with no base case.** Without a branch that stops the recursion, the type never resolves. Make the false branch return a concrete type.
- **Recursing on the wrong type.** `DeepAwait<V>` recurses on the captured inner type `V`, not on `T`. Recursing on `T` repeats the same step on the same input, and the compiler stops with `TS2589: Type instantiation is excessively deep and possibly infinite`.
- **Writing your own `Awaited` in real code.** The recursive unwrap is a good exercise, but the standard library's `Awaited<T>` already does the job and handles more edge cases, so use it instead.
```

## Practice

```task
id: multi-union-capture
title: Union two captured value types
goal: |
  Work in `~/lab/infer-and-inference`. Write `both.ts` with `type BothValues<T> = T extends { first: infer U; second: infer U } ? U : never`. Then add `const probe: BothValues<{ first: number; second: boolean }> = "x"` to force the compiler to print the combined type.

  Run `tsc --noEmit both.ts` and confirm that the two covariant captures combined into a union:

  ```
  both.ts(2,7): error TS2322: Type '"x"' is not assignable to type 'number | boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Use the same name `infer U` in both `first` and `second`.'
  - 'Object property values are covariant, so the captures combine as a union.'
  - 'Assigning a string reveals the `number | boolean` union.'
checks:
  - name: The two captures combine as a union
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit both.ts 2>&1 | grep -q "number | boolean" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > both.ts <<'EOF'
  type BothValues<T> = T extends { first: infer U; second: infer U } ? U : never
  const probe: BothValues<{ first: number; second: boolean }> = "x"
  EOF
  tsc --noEmit both.ts
```

```task
id: multi-recursive-unwrap
title: Unwrap nested promises to the bottom
goal: |
  Still in `~/lab/infer-and-inference`, write `unwrap.ts` with a recursive `type Deep<T> = T extends Promise<infer V> ? Deep<V> : T`. Then add `const probe: Deep<Promise<Promise<boolean>>> = "x"` to reveal the type at the bottom.

  Run `tsc --noEmit unwrap.ts` and confirm that the recursion went through both layers to `boolean`:

  ```
  unwrap.ts(2,7): error TS2322: Type 'string' is not assignable to type 'boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The true branch must apply `Deep` to the captured inner type, as `Deep<V>`, instead of returning `V`.'
  - 'The false branch returns `T`, which is the base case.'
  - 'Two `Promise` layers mean two recursive steps.'
checks:
  - name: The recursion reaches the innermost type
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit unwrap.ts 2>&1 | grep -q "assignable to type 'boolean'" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > unwrap.ts <<'EOF'
  type Deep<T> = T extends Promise<infer V> ? Deep<V> : T
  const probe: Deep<Promise<Promise<boolean>>> = "x"
  EOF
  tsc --noEmit unwrap.ts
```
