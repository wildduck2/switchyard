---
id: multiple-and-recursive-infer
title: "Multiple and recursive infer"
summary: "One conditional can carry more than one `infer`, and a conditional can call itself. Reuse the same `infer` name in two places and the compiler combines the matches — a union when the positions are covariant, an intersection when they are contravariant. Have the true branch refer back to the alias and it recurses, walking a nested type one layer at a time until a base case stops it. This lesson captures from two positions at once, reads the union-versus-intersection rule off real errors, and builds recursive conditionals that unwrap nested promises and flatten nested arrays."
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
    note: "The standard library's `Awaited<T>` is the recursive promise-unwrapper this lesson rebuilds. The release note explains why it recurses and the edge cases the real one handles."
  - title: "MDN: Array.prototype.flat"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/flat
    kind: docs
    note: "The runtime deep-flatten that the recursive `Flatten<T>` type mirrors at the type level. The type computes the element type a fully-flattened array would hold."
---

## Two captures, one name

A single conditional can declare several `infer` names, and something interesting happens when two of them share a name. The compiler has to reconcile the two matches into one type, and the rule it uses depends on *where* the captures sit. Start with two covariant positions — two property values of an object:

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

The same name `U` is captured from both `a` and `b`. Because those are **covariant** positions — ordinary output positions, where a wider type is safe — the compiler takes the **union**: `BothValues<{ a: string; b: number }>` is `string | number`. A value that could have come from either slot is one or the other, so the union is the honest result.

## The contravariant case gives an intersection

Now put the repeated name in a **contravariant** position — a function parameter. Parameters are the one place where the variance flips, because a function that accepts a wider type is the *less* capable one. Capture from two parameter positions and the compiler takes the **intersection** instead:

```console runnable
$ cat > contra.ts <<'EOF'
type ParamBoth<T> = T extends { f: (x: infer U) => void; g: (x: infer U) => void } ? U : never
const x: ParamBoth<{ f: (x: { a: 1 }) => void; g: (x: { b: 2 }) => void }> = {}
EOF

$ tsc --noEmit contra.ts
contra.ts(2,7): error TS2322: Type '{}' is not assignable to type '{ a: 1; } & { b: 2; }'.
  Property 'a' is missing in type '{}' but required in type '{ a: 1; }'.
```

Here `U` is captured from the parameter of `f` and the parameter of `g`, and the result is `{ a: 1; } & { b: 2; }` — the intersection, a value that satisfies *both* parameter types at once. The empty object fits neither, so the error prints the combined type. The rule to remember: **same `infer` name, covariant positions → union; contravariant positions → intersection.** It falls straight out of what is safe in each position.

```quiz
id: multi-variance
question: "In `T extends { a: infer U; b: infer U } ? U : never` applied to `{ a: string; b: boolean }`, what is `U`?"
options:
  - text: "`string | boolean` — covariant positions combine as a union"
    correct: true
  - "`string & boolean` — which is `never`"
  - "`string` — the first capture wins"
  - "`unknown`"
explain: "Object property values are covariant positions, so a repeated `infer` name combines its captures as a union. The intersection rule applies only to contravariant positions like function parameters."
```

## A conditional that calls itself

The true branch of a conditional can refer back to the alias it belongs to. That makes it recursive: it processes one layer, then hands the rest to itself. The classic case is unwrapping a promise all the way down, however many layers deep:

```console runnable
$ cat > deep.ts <<'EOF'
type DeepAwait<T> = T extends Promise<infer V> ? DeepAwait<V> : T
const a: DeepAwait<Promise<Promise<Promise<number>>>> = "x"
EOF

$ tsc --noEmit deep.ts
deep.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

`DeepAwait` matched the outer `Promise`, captured the inner type, and called itself on it — three times — until the type was no longer a promise and the false branch returned it. `DeepAwait<Promise<Promise<Promise<number>>>>` is `number`, the value at the bottom. A single-layer `T extends Promise<infer V> ? V : T` would have stopped at `Promise<Promise<number>>`; the self-reference is what drills through every layer. This is the standard library's `Awaited<T>`, rebuilt.

The same shape flattens nested arrays. The true branch captures the element type and recurses on it, so the result is the element type a fully-flattened array would hold:

```console runnable
$ cat > flat.ts <<'EOF'
type Flatten<T> = T extends readonly (infer E)[] ? Flatten<E> : T
const a: Flatten<number[][][]> = "x"
const b: Flatten<string[]> = 1
EOF

$ tsc --noEmit flat.ts
flat.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
flat.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

`Flatten<number[][][]>` is `number` — three array layers peeled away — and `Flatten<string[]>` is `string`, one layer. The base case is built in: the moment `T` is not an array, the match fails and the false branch returns `T`, which stops the recursion. A recursive conditional *must* have such a base case, or it would never terminate; here the failed match is the base case.

Because the recursively captured type is real, it describes a real runtime value. The leaf type of a deeply nested array is just the element at the bottom:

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

`Flatten<number[][][]>` resolved to `number`, and `42` is a `number` — the type walked three layers down at compile time to name the type the value actually has.

```quiz
id: multi-recursion-base
question: "Why does `type Flatten<T> = T extends readonly (infer E)[] ? Flatten<E> : T` terminate?"
options:
  - text: "When `T` is not an array the match fails, and the false branch returns `T` without recursing"
    correct: true
  - "The compiler caps recursion at three levels"
  - "`infer E` can only be used once"
  - "It does not terminate; it is rejected by the compiler"
explain: "The false branch is the base case: as soon as `T` stops being an array, the conditional returns `T` and the self-reference is never reached again. A recursive conditional needs exactly this kind of terminating branch."
```

```mistakes
- **Expecting a repeated `infer` name to always union.** It unions in covariant positions and intersects in contravariant ones (function parameters). The position decides, not the keyword.
- **Writing a recursive conditional with no base case.** Without a branch that stops recursing, the type never resolves. Make the false branch return a concrete type.
- **Recursing on the wrong type.** `DeepAwait<V>` recurses on the *captured* inner type `V`, not on `T`. Recursing on `T` again would loop forever on the same input.
- **Rebuilding `Awaited` in real code.** The deep-unwrap conditional is a great exercise, but the standard library's `Awaited<T>` already does it, with extra edge cases handled. Use it.
```

## Practice

```task
id: multi-union-capture
title: Union two captured value types
goal: |
  Work in `~/lab/infer-and-inference`. Write `both.ts` with `type BothValues<T> = T extends { first: infer U; second: infer U } ? U : never`, then `const probe: BothValues<{ first: number; second: boolean }> = "x"` to force the compiler to print the combined type.

  Run `tsc --noEmit both.ts` and confirm the two covariant captures combined into a union:

  ```
  both.ts(2,7): error TS2322: Type '"x"' is not assignable to type 'number | boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Use the same name `infer U` in both `first` and `second`.'
  - 'Object property values are covariant, so the captures union.'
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
  Still in `~/lab/infer-and-inference`, write `unwrap.ts` with a recursive `type Deep<T> = T extends Promise<infer V> ? Deep<V> : T`, then `const probe: Deep<Promise<Promise<boolean>>> = "x"` to reveal the bottom type.

  Run `tsc --noEmit unwrap.ts` and confirm the recursion drilled through both layers to `boolean`:

  ```
  unwrap.ts(2,7): error TS2322: Type 'string' is not assignable to type 'boolean'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The true branch must call `Deep<V>` on the captured inner type, not return `V`.'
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
