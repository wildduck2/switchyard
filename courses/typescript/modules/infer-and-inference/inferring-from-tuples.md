---
id: inferring-from-tuples
title: "Inferring from tuples"
summary: "A tuple type has an order and a fixed set of positions, and `infer` can capture any of them — the first element, the last, or the whole rest of the tuple after the head. Combined with the spread pattern `...infer Rest`, you can take a tuple apart the way you destructure an array at runtime, but entirely in types. This lesson captures a tuple's head, its tail, and its last element, reads each result back from the compiler, and shows how a spread in the pattern binds a tuple of everything that is left."
minutes: 23
objectives:
  - "Capture a tuple's first element with `[infer H, ...infer Rest]`"
  - "Capture the rest of a tuple as a tuple with `...infer Rest`"
  - "Capture a tuple's last element with `[...infer Init, infer L]`"
  - "Read a captured tuple type back from the compiler"
  - "See that `(infer E)[]` over a tuple collects the union of its slots"
sources:
  - title: "TypeScript Handbook: Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
  - title: "TypeScript Handbook: Variadic Tuple Types (4.0)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
resources:
  - title: "TypeScript Handbook: Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#tuple-types
    kind: docs
    note: "What a tuple type is — a fixed-length array where each position has its own type. The patterns in this lesson take those positions apart; this is the reference for how they are written in the first place."
  - title: "MDN: Destructuring assignment"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Destructuring_assignment
    kind: reference
    note: "The runtime `const [head, ...rest] = arr` that the type-level `[infer H, ...infer Rest]` mirrors. The pattern is deliberately the same shape, one level up in types."
---

## Taking a tuple apart in the pattern

At runtime you pull a list apart with destructuring: `const [first, ...rest] = items`. A tuple type can be taken apart the same way inside an `infer` pattern. Write `[infer H, ...infer Rest]` in the `extends` clause and the compiler matches a tuple with at least one element, binding `H` to the first position and `Rest` to a tuple of everything after it.

Start with the head — the first element's type:

```console runnable
$ mkdir -p ~/lab/infer-and-inference

$ cd ~/lab/infer-and-inference

$ cat > head.ts <<'EOF'
type Head<T extends readonly unknown[]> = T extends [infer H, ...infer _Rest] ? H : never
const h: Head<[string, number, boolean]> = 1
EOF

$ tsc --noEmit head.ts
head.ts(2,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`Head<[string, number, boolean]>` captured `H` as `string` — the first slot — so assigning `1` fails with `string` expected. The constraint `T extends readonly unknown[]` keeps the alias honest: it only accepts a tuple or array in the first place. The `_Rest` name has a leading underscore only to signal it is unused here; it is a normal capture.

## The rest is itself a tuple

The spread capture `...infer Rest` does not bind a single type — it binds a **tuple** of all the remaining positions, in order. To see that, capture the rest and assign it an empty tuple, which cannot fit:

```console runnable
$ cat > tail.ts <<'EOF'
type Tail<T extends readonly unknown[]> = T extends [infer _H, ...infer Rest] ? Rest : []
const t: Tail<[string, number, boolean]> = []
EOF

$ tsc --noEmit tail.ts
tail.ts(2,7): error TS2322: Type '[]' is not assignable to type '[number, boolean]'.
  Source has 0 element(s) but target requires 2.
```

The error names the captured type exactly: `Tail<[string, number, boolean]>` is `[number, boolean]`. The head was dropped and everything after it came back as a two-element tuple, keeping both the types and their order. An empty tuple has zero elements where two are required, which is why the assignment fails — and why the message is so informative.

```quiz
id: tuple-tail
question: "For `type Tail<T extends readonly unknown[]> = T extends [infer _H, ...infer Rest] ? Rest : []`, what is `Tail<[boolean, string]>`?"
options:
  - text: "`[string]` — a one-element tuple holding everything after the head"
    correct: true
  - "`string` — the second element's type"
  - "`[boolean, string]` — the tuple unchanged"
  - "`boolean | string`"
explain: "`...infer Rest` captures the remaining positions as a tuple, preserving order and length. Dropping the head `boolean` from `[boolean, string]` leaves the one-element tuple `[string]`."
```

## Capturing the last element

The spread can sit at the front of the pattern too. `[...infer Init, infer L]` matches a tuple with at least one element and binds `L` to the **last** position, with `Init` capturing everything before it:

```console runnable
$ cat > last.ts <<'EOF'
type Last<T extends readonly unknown[]> = T extends [...infer _Init, infer L] ? L : never
const l: Last<[string, number, boolean]> = "x"
EOF

$ tsc --noEmit last.ts
last.ts(2,7): error TS2322: Type 'string' is not assignable to type 'boolean'.
```

`Last<[string, number, boolean]>` captured `L` as `boolean`, the final slot, so the string fails. A tuple has a known length, so the compiler can match a pattern anchored at the end just as easily as one anchored at the front — something it cannot do for a plain array, whose length is unknown.

## An array pattern collects the union

There is a telling contrast between the tuple patterns above and the array pattern from the previous lesson. Apply `(infer E)[]` — the array pattern — to a tuple, and because an array pattern has a single element slot, the compiler folds every tuple position into one union:

```console runnable
$ cat > elem.ts <<'EOF'
type ElementOf<T> = T extends readonly (infer E)[] ? E : never
const e: ElementOf<[string, number]> = true
EOF

$ tsc --noEmit elem.ts
elem.ts(2,7): error TS2322: Type 'boolean' is not assignable to type 'string | number'.
```

`ElementOf<[string, number]>` is `string | number` — the array pattern cannot keep the positions apart, so it captures the single element type that covers all of them, their union. Use a positional tuple pattern (`[infer H, ...]`) when you care *which* slot; use the array pattern (`(infer E)[]`) when you want the combined element type and the order does not matter.

```quiz
id: tuple-array-pattern
question: "What is `ElementOf<[boolean, string, boolean]>` for `type ElementOf<T> = T extends readonly (infer E)[] ? E : never`?"
options:
  - text: "`string | boolean` — the array pattern captures the union of all slots"
    correct: true
  - "`boolean` — the first slot"
  - "`[boolean, string, boolean]`"
  - "`never`"
explain: "An array pattern has one element slot, so it folds every tuple position into a single union. The duplicate `boolean` collapses, leaving `string | boolean`. A positional tuple pattern is what keeps the slots distinct."
```

```mistakes
- **Expecting `...infer Rest` to be one type.** It captures a *tuple* of the remaining positions, not a union and not a single element. `Tail<[a, b, c]>` is `[b, c]`.
- **Dropping the tuple constraint.** Without `T extends readonly unknown[]`, the alias accepts non-array types and the patterns silently take the false branch. Constrain the parameter so misuse is an error.
- **Using an array pattern when position matters.** `(infer E)[]` over a tuple gives the union of all slots and loses the order. Use `[infer H, ...]` to keep positions distinct.
- **Forgetting the base case.** A pattern like `[infer H, ...]` does not match the empty tuple `[]`, so the false branch runs for it. Decide what the false branch returns — often `never` or `[]`.
```

## Practice

```task
id: tuple-first-rest
title: Split a tuple into head and tail
goal: |
  Work in `~/lab/infer-and-inference`. Write `split.ts` with two conditional types over `T extends readonly unknown[]`: `type First<T ...> = T extends [infer H, ...infer _R] ? H : never` and `type Rest<T ...> = T extends [infer _H, ...infer R] ? R : []`.

  Add `const r: Rest<[string, number, boolean]> = []` to force the compiler to print the captured tail, and run `tsc --noEmit split.ts`. The error must show the tail is a two-element tuple:

  ```
  split.ts(3,7): error TS2322: Type '[]' is not assignable to type '[number, boolean]'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The head pattern is `[infer H, ...infer _R]`; the rest pattern is `[infer _H, ...infer R]`.'
  - 'Assigning `[]` to `Rest<...>` prints the expected tuple in the error.'
  - 'Both aliases need the constraint `T extends readonly unknown[]`.'
checks:
  - name: The captured tail is the tuple [number, boolean]
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit split.ts 2>&1 | grep -q "target requires 2" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > split.ts <<'EOF'
  type First<T extends readonly unknown[]> = T extends [infer H, ...infer _R] ? H : never
  type Rest<T extends readonly unknown[]> = T extends [infer _H, ...infer R] ? R : []
  const r: Rest<[string, number, boolean]> = []
  EOF
  tsc --noEmit split.ts
```

```task
id: tuple-last-run
title: Read the last element at runtime
goal: |
  Still in `~/lab/infer-and-inference`, write `last.ts` with `type Last<T extends readonly unknown[]> = T extends [...infer _Init, infer L] ? L : never`, then a tuple value `const row: [string, number, boolean] = ["id", 7, true]` and a line that annotates its last element with `Last<typeof row>` and prints it.

  The file must type-check, and running it must print exactly:

  ```
  true
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The last-element pattern is `[...infer _Init, infer L]`.'
  - 'Give `row` an explicit tuple type `[string, number, boolean]` so its positions stay distinct.'
  - 'Annotate `row[2]` with `Last<typeof row>` and `console.log` it.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit last.ts && echo clean
    expect: clean
  - name: It prints the last element
    run: cd /home/learner/lab/infer-and-inference && node last.ts
    expect: "true"
solution: |
  cd ~/lab/infer-and-inference
  cat > last.ts <<'EOF'
  type Last<T extends readonly unknown[]> = T extends [...infer _Init, infer L] ? L : never

  const row: [string, number, boolean] = ["id", 7, true]
  const final: Last<typeof row> = row[2]
  console.log(final)
  EOF
  tsc --noEmit last.ts
  node last.ts
```
