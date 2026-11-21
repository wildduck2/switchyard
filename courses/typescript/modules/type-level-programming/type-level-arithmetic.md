---
id: type-level-arithmetic
title: "Type-level arithmetic"
summary: "TypeScript's type system has no `+` for number literals. You can still add, subtract and count at the type level by representing a number as the length of a tuple, building a tuple of that length with tail recursion and reading the length back with the `[\"length\"]` indexed access. This lesson builds the counting primitive, derives `Add` by joining two tuples and `Subtract` by matching one tuple off the front of another, and confirms each result with the error probe. Then it runs into the limit that every tuple counter shares, the `TS2589` depth cap at a length of 1000."
minutes: 27
objectives:
  - "Represent a number as the length of a tuple, and read it back with `T[\"length\"]`"
  - "Build a tuple of length `N` with a tail-recursive counter type"
  - "Define `Add` by joining two built tuples and taking the length"
  - "Define `Subtract` by matching one tuple off the front of another with `infer`"
  - "Hit the `TS2589` cap, and know that each operand must stay below 1000"
sources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript 4.0 Release Notes: Variadic Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
    kind: reference
    note: "Variadic tuple types arrived in TypeScript 4.0, and with them the spread `[...A, ...B]` that `Add` uses to join two tuples. The lesson's addition is that spread followed by a length lookup."
  - title: "TypeScript 4.5 Release Notes: Tail-Recursion Elimination on Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html#tail-recursion-elimination-on-conditional-types
    kind: reference
    note: "This explains why the tuple counter reaches a length of 999 before `TS2589`, and not about 50. When a branch of a conditional type is another conditional type, the compiler can evaluate it without a new level of nesting. [[recursive-and-variadic-types]] covers the depth rules."
---

## There is no `+` on types

You cannot add two number literals in the type system. There is no `2 + 3` that gives the type `5`, because the `+` operator does not exist at the type level. What the type system has is tuples, and a tuple knows its own length as a literal type. Type-level arithmetic rests on that fact. You represent the number `N` as a tuple with `N` elements, and you read the number back with `T["length"]`.

The counting primitive comes first. It is a tail-recursive type that builds a tuple by appending one element at a time until the length reaches `N`:

```console runnable
$ mkdir -p ~/lab/type-level-programming

$ cd ~/lab/type-level-programming

$ cat > count.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

const three: BuildTuple<3>["length"] = 3
console.log(three)
EOF

$ tsc --noEmit count.ts

$ node count.ts
3
```

`BuildTuple<3>` is the tuple type `[unknown, unknown, unknown]`, and `BuildTuple<3>["length"]` reads its length back as the literal `3`. `tsc` prints nothing, so the annotation accepts `3`, and `node` prints the value. The recursion has the tail-recursive accumulator shape from [[recursive-and-variadic-types]]. It starts with an empty `Acc`, stops when `Acc["length"]` reaches `N` and otherwise recurses with one more element spread in. Every operation below is built on this `BuildTuple`.

## Addition is concatenation

To add `A` and `B`, build a tuple of length `A` and a tuple of length `B`, join them with the spread `[...X, ...Y]` and read the combined length:

```console runnable
$ cat > add.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

type Add<A extends number, B extends number> =
  [...BuildTuple<A>, ...BuildTuple<B>]["length"]

type Sum = Add<2, 3>
const s: Sum = 99
EOF

$ tsc --noEmit add.ts
add.ts(8,7): error TS2322: Type '99' is not assignable to type '5'.
```

The error probe reports the result. The position `(8,7)` points at `s`, and the expected type is `5`, so `Add<2, 3>` is `5`. The spread `[...BuildTuple<2>, ...BuildTuple<3>]` is a five-element tuple, and its `["length"]` is the literal `5`. Nothing adds anywhere, since there is only tuple building and a length lookup, but the result is addition. Larger operands work the same way. Because the length is a number literal type, an annotated constant can hold the value, and the program can print it:

```console runnable
$ cat > add2.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>
type Add<A extends number, B extends number> =
  [...BuildTuple<A>, ...BuildTuple<B>]["length"]

const total: Add<12, 7> = 19
console.log(total)
EOF

$ tsc --noEmit add2.ts

$ node add2.ts
19
```

`tsc` prints nothing, so `Add<12, 7>` computed to `19` and the annotation accepted the value. The program prints it.

```quiz
id: tla-represent
question: "How is the number `N` represented so that the type system can do arithmetic with it?"
options:
  - text: "As a tuple with `N` elements, because the tuple's `[\"length\"]` is the number literal `N`"
    correct: true
  - "As a string of `N` characters, because a string literal type knows its length"
  - "As a union of `N` literal types, because a union knows how many members it has"
  - "As a `number` subtype built with `+`, because `+` works on literal types"
explain: "Type-level arithmetic encodes a number as the length of a tuple. Building a tuple of a given length and reading `[\"length\"]` is how you convert between a number literal and its tuple, because `+` does not exist on types."
```

## Subtraction is pattern-matching off the front

Subtraction reverses the idea. To compute `A - B`, build a tuple of length `A`. Then a conditional type with `infer` matches `B` elements off the front and captures the rest, and the length of the rest is the difference:

```console runnable
$ cat > sub.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

type Subtract<A extends number, B extends number> =
  BuildTuple<A> extends [...BuildTuple<B>, ...infer Rest] ? Rest["length"] : never

const d: Subtract<10, 4> = 6
console.log(d)
EOF

$ tsc --noEmit sub.ts

$ node sub.ts
6
```

`Subtract<10, 4>` built a ten-element tuple, matched the first four against `BuildTuple<4>` and captured the remaining six as `infer Rest`. `Rest["length"]` is `6`, so `tsc` accepts the annotation, and `node` prints `6`. The pattern `[...BuildTuple<B>, ...infer Rest]` is the type-level version of "drop the first `B` items and count what is left." The probe shows that the compiler computed `6` and not `7`:

```console runnable
$ cat > sub2.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>
type Subtract<A extends number, B extends number> =
  BuildTuple<A> extends [...BuildTuple<B>, ...infer Rest] ? Rest["length"] : never

const d: Subtract<10, 4> = 7
EOF

$ tsc --noEmit sub2.ts
sub2.ts(6,7): error TS2322: Type '7' is not assignable to type '6'.
```

The error at `(6,7)` points at `d`, and the expected type is `6`. You now have the three operations, counting, adding and subtracting, that most type-level arithmetic is built from. Multiplication is repeated addition, and a comparison can check whether a subtraction matches or falls through to `never`. Each is one more recursion on top of these primitives.

## The hard wall: TS2589

Type-level arithmetic has a ceiling. The counter recurses once per element, and the compiler caps the depth of recursive instantiation. A tail-recursive `BuildTuple` reaches a length of 999, but the thousandth element hits the limit:

```console runnable
$ cat > cap.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

type Big = BuildTuple<1000>["length"]
const b: Big = 1000
EOF

$ tsc --noEmit cap.ts
cap.ts(4,12): error TS2589: Type instantiation is excessively deep and possibly infinite.
```

`TS2589` is the compiler refusing to recurse further, the safety limit that [[recursive-and-variadic-types]] covers in depth. The position `(4,12)` points at `BuildTuple<1000>`, the instantiation that went too deep. For arithmetic, the limit applies to each operand, because each one is built by its own recursion. `Add<A, B>` needs `A` and `B` each below 1000, but the sum can be larger. `Add<900, 900>` is `1800`, because the spread that joins the two tuples does not recurse. With the count at 999, `cap.ts` type-checks. Tuple arithmetic is exact for small numbers and unavailable for large ones.

```quiz
id: tla-cap
question: "Why does type-level tuple arithmetic fail for large numbers with `TS2589`?"
options:
  - text: "The counter recurses once per element, and the compiler caps the recursion depth, so a length of 1000 goes past the cap"
    correct: true
  - "Large number literals are not valid types, because a literal type must fit in a byte"
  - "The arithmetic overflows above 255, because tuple lengths wrap around, and the compiler reports the overflow"
  - "`[\"length\"]` returns `number` above 1000, because a long tuple loses its literal length"
explain: "Building a tuple of length `N` takes `N` levels of recursive instantiation. The compiler's depth cap stops that at a length of 1000 with `TS2589`, so tuple arithmetic works only for small operands. There is no overflow and no wrong answer. The computation is refused, not evaluated wrongly."
```

```mistakes
- **Using type-level arithmetic when a runtime number would do.** If you need the sum only at runtime, write `a + b`. Tuple arithmetic exists to make the type of a value depend on a count, such as a fixed-length tuple or a padded string, not to replace ordinary math.
- **Forgetting the operand cap.** Each operand is built as its own tuple, so `Add<1000, 1>` fails with `TS2589`, while `Add<900, 900>` works and gives `1800`. Keep every count that the types build below 1000, and in practice in the low hundreds, because each level of recursion also costs compile time.
- **Writing a counter that is not tail-recursive.** A branch such as `[unknown, ...BuildTuple<...>]` wraps the recursive call, so the compiler cannot treat it as a tail call, and `TS2589` arrives after about 50 levels instead of 1000. Make the recursive call the whole branch, and pass the accumulator along.
- **Expecting negative or fractional results.** Tuples have lengths that are whole numbers, zero or above. `Subtract<4, 10>` cannot build a tuple of negative length, so the pattern does not match, and the type falls through to `never`. Model only the numbers that tuples can represent.
```

## Practice

```task
id: tla-add
title: Add two numbers at the type level
goal: |
  Work in `~/lab/type-level-programming`. Write `adder.ts` with two types:

  - The tail-recursive counter `type BuildTuple<N extends number, Acc extends unknown[] = []> = Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>`.
  - The sum `type Add<A extends number, B extends number> = [...BuildTuple<A>, ...BuildTuple<B>]["length"]`.

  Then add `const total: Add<8, 9> = 17` and print `total`. If `Add` is wrong, the annotation rejects `17`.

  `adder.ts` must type-check under `strict`. The check looks for `BuildTuple<A>, ...BuildTuple<B>`, and the output of `node adder.ts` must be exactly:

  ```
  17
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - '`Add` concatenates two built tuples and reads `["length"]`.'
  - 'The recursive call in `BuildTuple` must be the whole false branch, so that it is a tail call.'
  - 'Print with `console.log(total)`.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict adder.ts && echo clean
    expect: clean
  - name: Add concatenates two built tuples
    run: cd /home/learner/lab/type-level-programming && grep -q 'BuildTuple<A>, ...BuildTuple<B>' adder.ts && echo ok
    expect: ok
  - name: It prints the computed sum
    run: cd /home/learner/lab/type-level-programming && node adder.ts
    expect: "17"
solution: |
  cd ~/lab/type-level-programming
  cat > adder.ts <<'EOF'
  type BuildTuple<N extends number, Acc extends unknown[] = []> =
    Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

  type Add<A extends number, B extends number> =
    [...BuildTuple<A>, ...BuildTuple<B>]["length"]

  const total: Add<8, 9> = 17
  console.log(total)
  EOF
  tsc --noEmit --strict adder.ts
  node adder.ts
```

```task
id: tla-subtract
title: Subtract by matching off the front
goal: |
  Work in `~/lab/type-level-programming`. Write `minus.ts` with the same `BuildTuple` and `type Subtract<A extends number, B extends number> = BuildTuple<A> extends [...BuildTuple<B>, ...infer Rest] ? Rest["length"] : never`. The pattern `[...BuildTuple<B>, ...infer Rest]` drops the first `B` elements, and `Rest["length"]` counts the rest. Then add `const diff: Subtract<15, 6> = 9` and print `diff`.

  `minus.ts` must type-check under `strict`. The check looks for `infer Rest`, and the output of `node minus.ts` must be exactly:

  ```
  9
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Reuse the tail-recursive `BuildTuple` from the previous task.'
  - '`Subtract` matches `B` elements off the front with a spread and captures the rest with `infer Rest`.'
  - '`Subtract<15, 6>` is `9`.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict minus.ts && echo clean
    expect: clean
  - name: Subtract uses infer Rest after a spread
    run: cd /home/learner/lab/type-level-programming && grep -q 'infer Rest' minus.ts && echo ok
    expect: ok
  - name: It prints the computed difference
    run: cd /home/learner/lab/type-level-programming && node minus.ts
    expect: "9"
solution: |
  cd ~/lab/type-level-programming
  cat > minus.ts <<'EOF'
  type BuildTuple<N extends number, Acc extends unknown[] = []> =
    Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

  type Subtract<A extends number, B extends number> =
    BuildTuple<A> extends [...BuildTuple<B>, ...infer Rest] ? Rest["length"] : never

  const diff: Subtract<15, 6> = 9
  console.log(diff)
  EOF
  tsc --noEmit --strict minus.ts
  node minus.ts
```
