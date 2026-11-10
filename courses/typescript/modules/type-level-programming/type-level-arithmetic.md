---
id: type-level-arithmetic
title: "Type-level arithmetic"
summary: "TypeScript's type system has no `+` on number literals, yet you can still add, subtract and count at the type level — by representing a number as the *length* of a tuple, building a tuple of that length by tail recursion, and reading lengths back with the `[\"length\"]` indexed access. This lesson builds the counting primitive, derives `Add` by concatenating two tuples and `Subtract` by pattern-matching one tuple off the front of another, confirms each result with the error probe, and then runs straight into the hard wall every tuple counter shares: the `TS2589` depth cap at a length of 1000."
minutes: 27
objectives:
  - "Represent a number as the length of a tuple, read back with `T[\"length\"]`"
  - "Build a tuple of length `N` with a tail-recursive counter type"
  - "Define `Add` by concatenating two built tuples and taking the length"
  - "Define `Subtract` by matching one tuple off the front of another with `infer`"
  - "Hit the `TS2589` cap and know that tuple arithmetic is bounded to the low hundreds"
sources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript 4.0 release notes: Variadic Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
    kind: reference
    note: "`[...A, ...B]` — the tuple spread that `Add` uses to concatenate — arrived here. The lesson's addition is a spread followed by a length lookup."
  - title: "TypeScript 4.5 release notes: Tail-recursion elimination on conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html#tail-recursion-elimination-on-conditional-types
    kind: reference
    note: "Why the tuple counter reaches a length of ~1000 before `TS2589` rather than ~50: the recursive call is a tail call, which the compiler optimises. The depth mechanics are the subject of [[recursive-and-variadic-types]]."
---

## There is no `+` on types

You cannot add two number literals in the type system. There is no `2 + 3` that yields the type `5`; the `+` operator does not exist at the type level. What the type system *does* have is tuples, and a tuple knows its own length as a literal type. That one fact is the whole foundation of type-level arithmetic: **represent the number `N` as a tuple with `N` elements, and read the number back with `T["length"]`.**

First, the counting primitive — a tail-recursive type that builds a tuple of `N` elements by appending one at a time until its length reaches `N`:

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

`BuildTuple<3>` is the tuple type `[unknown, unknown, unknown]`, and `BuildTuple<3>["length"]` reads its length back as the literal `3`. The recursion is the same tail-recursive accumulator shape you saw in [[recursive-and-variadic-types]]: start with an empty `Acc`, stop when `Acc["length"]` reaches `N`, otherwise recurse with one more element spread in. This `BuildTuple` is the primitive every operation below is built on.

## Addition is concatenation

To add `A` and `B`, build a tuple of length `A`, build a tuple of length `B`, concatenate them with the spread `[...X, ...Y]`, and read the combined length:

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

The error probe reports it: `Add<2, 3>` is `5`. The concatenation `[...BuildTuple<2>, ...BuildTuple<3>]` is a five-element tuple, and its `["length"]` is the literal `5`. There is no addition happening anywhere — only tuple building and a length lookup — but the result is exactly addition. Larger operands work the same way, and you can read the value back at runtime because the length is a real number literal:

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

`Add<12, 7>` computed to `19`, the annotation accepted `19`, and the program prints it.

```quiz
id: tla-represent
question: "How is the number `N` represented so the type system can do arithmetic with it?"
options:
  - text: "As a tuple with `N` elements; the number is read back with `T[\"length\"]`"
    correct: true
  - "As a string of `N` characters"
  - "As a union of `N` literal types"
  - "As a recursive `number` subtype built with `+`"
explain: "Type-level arithmetic encodes a number as the length of a tuple. Building a tuple of a given length and reading `[\"length\"]` is how you convert between a number literal and its tuple representation; `+` does not exist on types."
```

## Subtraction is pattern-matching off the front

Subtraction reverses the idea. To compute `A - B`, build a tuple of length `A`, then use a conditional type with `infer` to match `B`-many elements off the front and capture the rest — the rest's length is the difference:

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

`Subtract<10, 4>` built a ten-element tuple, matched the first four against `BuildTuple<4>`, and captured the remaining six as `infer Rest`. `Rest["length"]` is `6`. The pattern `[...BuildTuple<B>, ...infer Rest]` is the type-level equivalent of "drop the first `B` items and count what is left." Probe it to be sure the compiler agrees it is `6`, not `7`:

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

The probe confirms it: the expected type is `6`. You now have the three operations — count, add, subtract — that most type-level arithmetic is built from. Multiplication is repeated addition, comparison is "can I subtract without going negative," and so on, each one more recursion stacked on these primitives.

## The hard wall: TS2589

Type-level arithmetic has a ceiling, and it arrives fast. The counter recurses once per element, and the compiler caps recursive instantiation depth. A tail-recursive `BuildTuple` reaches a length of 999, but the thousandth element trips the limiter:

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

`TS2589` is the compiler refusing to recurse further — the same safety limit covered in depth in [[recursive-and-variadic-types]]. For arithmetic it means every operand must stay under the cap: `Add<A, B>` needs `A` and `B` each below 1000 just to build their tuples, and an operation that recurses *per unit* rather than per operand (a naive multiply) blows the cap at far smaller numbers. Back the count off by one and it is fine — 999 builds cleanly — but the lesson is that tuple arithmetic is **bounded**. It is exact for small numbers and simply unavailable for large ones.

```quiz
id: tla-cap
question: "Why does type-level tuple arithmetic fail for large numbers with `TS2589`?"
options:
  - text: "The tuple counter recurses once per element and the compiler caps recursion depth, so a length near 1000 exceeds the cap"
    correct: true
  - "Large number literals are not valid TypeScript types"
  - "The arithmetic is wrong above 255 and the compiler detects the overflow"
  - "`[\"length\"]` returns `number` instead of a literal above 1000"
explain: "Building a tuple of length `N` takes `N` levels of recursive instantiation. The compiler's depth cap (`TS2589`) stops that around 1000, so tuple arithmetic is exact only for small operands. There is no overflow and no wrong answer — the computation is refused, not mis-evaluated."
```

```mistakes
- **Reaching for type-level arithmetic when a runtime number would do.** If you only need the sum at runtime, write `a + b`. Tuple arithmetic exists to make the *type* of a value depend on a count — a fixed-length tuple, a padded string — not to replace ordinary math.
- **Forgetting the operand cap.** `Add<900, 900>` fails because each operand must first be built as a tuple, and 900 is already most of the way to the limit. Design type-level counts to stay in the low hundreds.
- **Writing a non-tail counter.** `[unknown, ...BuildTuple<...>]` wraps the recursive call and forfeits tail-recursion elimination, so it hits `TS2589` near 50 instead of 1000. Keep the recursive call the whole branch and thread the accumulator.
- **Expecting negative or fractional results.** Tuples have non-negative integer lengths. `Subtract<4, 10>` cannot build a negative-length tuple; the pattern fails to match and the type falls through to `never`. Model only the number range tuples can represent.
```

## Practice

```task
id: tla-add
title: Add two numbers at the type level
goal: |
  Work in `~/lab/type-level-programming`. Write `adder.ts` with the tail-recursive `type BuildTuple<N extends number, Acc extends unknown[] = []> = Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>` and `type Add<A extends number, B extends number> = [...BuildTuple<A>, ...BuildTuple<B>]["length"]`. Then define `const total: Add<8, 9> = 17` and print it:

  ```
  17
  ```

  If `Add` is wrong, the annotation `const total: Add<8, 9> = 17` will not accept `17`.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - '`Add` concatenates two built tuples and reads `["length"]`.'
  - 'The recursive call in `BuildTuple` must be the whole false branch (a tail call).'
  - 'Print with `console.log(total)`.'
checks:
  - name: The file type-checks cleanly under strict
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
  Still in `~/lab/type-level-programming`, write `minus.ts` with the same `BuildTuple`, then `type Subtract<A extends number, B extends number> = BuildTuple<A> extends [...BuildTuple<B>, ...infer Rest] ? Rest["length"] : never`. Define `const diff: Subtract<15, 6> = 9` and print it:

  ```
  9
  ```

  The pattern `[...BuildTuple<B>, ...infer Rest]` drops the first `B` elements and counts the rest.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Reuse the tail-recursive `BuildTuple` from the previous task.'
  - '`Subtract` matches `B`-many elements off the front with a spread and captures `infer Rest`.'
  - '`Subtract<15, 6>` is `9`.'
checks:
  - name: The file type-checks cleanly under strict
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
