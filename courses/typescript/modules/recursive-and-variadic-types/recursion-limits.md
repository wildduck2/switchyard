---
id: recursion-limits
title: "Recursion limits"
summary: "A recursive conditional type can count, build a tuple or walk a structure, but the compiler limits how deep it recurses and gives up with `TS2589: Type instantiation is excessively deep and possibly infinite`. The limit is high for a tail-recursive type, where the recursive call is the whole branch, and much lower for one that wraps the recursive call in another type. This lesson builds a type that recurses, pushes it until it hits `TS2589` and shows the one change, making the recursion a tail call, that lets the same logic go about twenty times deeper."
minutes: 26
objectives:
  - "Build a tail-recursive conditional type that accumulates a tuple"
  - "Trigger `TS2589` by recursing past the depth limit"
  - "Find the depth limit of a tail-recursive type, which reaches 999 levels"
  - "Recognize a recursion that is not a tail call and why it hits the limit far sooner"
  - "Restructure a recursive type into a tail call so that it recurses further"
sources:
  - title: "TypeScript 4.5 release notes: Tail-recursion elimination on conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html#tail-recursion-elimination-on-conditional-types
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript 4.1 release notes: Recursive conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#recursive-conditional-types
    kind: reference
    note: "The release that let a conditional type refer to itself in its branches, which this lesson builds on. The notes also warn that such types can slow down type checking and hit an internal recursion limit."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: docs
    note: "The reference for indexed access types such as `Acc[\"length\"]`, the lookup that drives the counter. An earlier module covers the `T[K]` syntax in full."
---

## A type that counts

A recursive conditional type can compute. This one builds a tuple of `N` copies of `T` by appending to an accumulator until the accumulator's length reaches `N`:

```text
type Repeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>
```

Read it as a loop. `Acc` starts empty. Each step asks whether `Acc["length"]` equals `N` yet. If it does, the type stops and returns `Acc`. If not, it recurses with one more `T` added to the accumulator. To see what it produces for a small `N`, assign a `string` to the computed type and read the type that the compiler expected:

```console runnable
$ mkdir -p ~/lab/recursive-and-variadic-types

$ cd ~/lab/recursive-and-variadic-types

$ cat > repeat.ts <<'EOF'
type Repeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>

const three: Repeat<0, 3> = "x"
EOF

$ tsc --noEmit repeat.ts
repeat.ts(4,7): error TS2322: Type 'string' is not assignable to type '[0, 0, 0]'.
```

`Repeat<0, 3>` computed to `[0, 0, 0]`, which the error prints as the expected type. The recursion added three elements and stopped. This is how you read a computed type without a `.d.ts` file. Assign it a value that it is not, and the message tells you what it is.

## Pushing it until it breaks

The recursion has a limit. Ask for a tuple of 1000, and the compiler refuses:

```console runnable
$ cat > toodeep.ts <<'EOF'
type Repeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>

type Big = Repeat<0, 1000>
const big: Big = []
EOF

$ tsc --noEmit toodeep.ts
toodeep.ts(4,12): error TS2589: Type instantiation is excessively deep and possibly infinite.
```

`TS2589` is the compiler protecting itself. A recursive type that is written wrong could recurse forever and hang the compiler, so the compiler limits how many steps one recursive instantiation may take. `Repeat<0, 1000>` needs a thousand steps, which goes past that limit. The message says "excessively deep and possibly infinite" because the compiler cannot tell a very deep recursion from an infinite one. The position `(4,12)` points at the instantiation that went too far, `Repeat<0, 1000>` on line 4.

Ask for one fewer, and it compiles. `Repeat<0, 999>` is fine, and you can read its length back as the literal `999`:

```console runnable
$ cat > big999.ts <<'EOF'
type Repeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>

type Big = Repeat<0, 999>
const len: Big["length"] = 999
console.log(len)
EOF

$ tsc --noEmit big999.ts

$ node big999.ts
999
```

`tsc` prints nothing, so `Big["length"]` is the literal type `999`, and the assignment fits. The limit for this type is 1000: 999 recursive steps succeed, and the thousandth fails. That is a lot of depth, and the next section shows that this type gets it only because of its shape.

```quiz
id: rl-ts2589
question: "What does `TS2589: Type instantiation is excessively deep and possibly infinite` mean?"
options:
  - text: "A recursive type went past the compiler's depth limit, which guards against a type that never terminates"
    correct: true
  - "The type has a syntax error, so the compiler cannot parse it"
  - "The program will crash at runtime, because the call stack overflows"
  - "The type is correct but slow, so the message is only a warning"
explain: "`TS2589` is a safety limit. A recursive conditional type that nests too deeply is stopped, because the compiler cannot tell a very deep recursion from an infinite one. It is a compile-time guard, not a runtime error."
```

## Tail calls reach deeper

`Repeat` gets to 999 because its recursive call is a *tail call*. The recursive reference `Repeat<T, N, [...Acc, T]>` is the whole false branch, with nothing wrapped around it. Since TypeScript 4.5, the compiler recognizes this shape and evaluates the steps in a loop instead of nesting a new instantiation for each one. The loop allows up to 1000 steps, which is the limit that you hit in the previous section.

Break the tail call, and the limit drops sharply. This version wraps the recursive call in a tuple, `[T, ...BadRepeat<...>]`, so the result of each recursive call still has to be spread into an outer tuple. That is no longer a tail call:

```console runnable
$ cat > nontail.ts <<'EOF'
type BadRepeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : [T, ...BadRepeat<T, N, [...Acc, T]>]

type X = BadRepeat<0, 500>
const x: X = []
EOF

$ tsc --noEmit nontail.ts
nontail.ts(4,10): error TS2589: Type instantiation is excessively deep and possibly infinite.
nontail.ts(5,7): error TS2322: Type '[]' is not assignable to type '[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, ...any[]]'.
  Source has 0 element(s) but target requires 49.
```

Asking for only 500 already fails with `TS2589`, this time at `BadRepeat<0, 500>` on line 4. The second error shows how far the recursion got. Where the compiler gave up, it used `any` for the rest of the tuple, so `X` is 49 zeros followed by `...any[]`, and the last line says that the target "requires 49" elements. This version stopped after 49 levels, about twenty times sooner than `Repeat`. The only difference between the two types is whether the recursive call stands alone or sits inside `[T, ...]`, and that one difference costs more than 900 levels.

When a recursive type needs to go deep, make the recursion a tail call. Carry the growing result in an accumulator type parameter such as `Acc` and return it at the base case, instead of building the result around each recursive call on the way back out.

```quiz
id: rl-tail-call
question: "Why does `Repeat` reach 999 levels while `BadRepeat` stops near fifty?"
options:
  - text: "In `Repeat` the recursive call is the whole branch, and in `BadRepeat` it sits inside `[T, ...]`, so each step nests"
    correct: true
  - "`Repeat` declares its type parameters in a different order, which the compiler reads faster"
  - "`BadRepeat` has a syntax error, so the compiler stops early"
  - "`Repeat` runs at runtime and `BadRepeat` does not"
explain: "Tail-recursion elimination applies only when the recursive reference is the whole branch, with nothing wrapped around it. `Repeat` qualifies and gets the high limit. `BadRepeat` wraps the call in a tuple, so each step nests, and the limit arrives far sooner."
```

```mistakes
- **Treating `TS2589` as a bug in your type.** It often means that a correct type recurses too deeply or is not a tail call. Try restructuring it as a tail call before you assume that the logic is wrong.
- **Wrapping the recursive call in another type.** `[T, ...Recur<...>]` loses tail-recursion elimination. Carry the result in an accumulator parameter and return the accumulator at the base case instead.
- **Forgetting the base case.** A conditional type with no branch that stops recurses until `TS2589` every time. In `Acc["length"] extends N ? Acc : ...`, the true branch is the base case, because it returns without recursing.
- **Relying on the exact number 1000.** It is the current limit for a tail-recursive type, not a promised constant. Keep recursion to a few hundred levels at most, and if a type needs thousands, rethink the approach.
```

## Practice

```task
id: rl-fixed-length
title: Build a fixed-length tuple type by recursion
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `five.ts` with the tail-recursive `type Repeat<T, N extends number, Acc extends T[] = []> = Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>`, a `const zeros: Repeat<0, 5>` set to exactly `[0, 0, 0, 0, 0]` and a line that prints its length:

  ```
  5
  ```

  The recursion computed the required length into the type, so a wrong number of elements fails. With four zeros, `tsc` reports:

  ```
  five.ts(4,7): error TS2322: Type '[0, 0, 0, 0]' is not assignable to type '[0, 0, 0, 0, 0]'.
    Source has 4 element(s) but target requires 5.
  ```
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The recursive call `Repeat<T, N, [...Acc, T]>` must be the whole false branch, which keeps it a tail call.'
  - '`Repeat<0, 5>` is the tuple type `[0, 0, 0, 0, 0]`, so assign exactly five zeros.'
  - 'Print `zeros.length`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit --strict five.ts && echo clean
    expect: clean
  - name: It uses a recursive accumulator
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q '\.\.\.Acc' five.ts && echo ok
    expect: ok
  - name: It prints the computed length
    run: cd /home/learner/lab/recursive-and-variadic-types && node five.ts
    expect: '5'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > five.ts <<'EOF'
  type Repeat<T, N extends number, Acc extends T[] = []> =
    Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>

  const zeros: Repeat<0, 5> = [0, 0, 0, 0, 0]
  console.log(zeros.length)
  EOF
  tsc --noEmit --strict five.ts
  node five.ts
```

```task
id: rl-depth-300
title: Reach a depth a non-tail recursion cannot
goal: |
  Still in `~/lab/recursive-and-variadic-types`, write `deep.ts` with the same tail-recursive `Repeat`. Then read the length of `Repeat<0, 300>` back as a literal and print it:

  ```
  const len: Repeat<0, 300>["length"] = 300
  console.log(len)
  ```

  The file must type-check with no errors. That shows a tail-recursive type reaching 300 levels, a depth that the wrapped `[T, ...Recur]` form never reaches, because it gives up near fifty. The output is:

  ```
  300
  ```
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Reuse the exact tail-recursive `Repeat` from the previous task.'
  - 'Annotate `len` with `Repeat<0, 300>["length"]` and assign `300`.'
  - 'If you get `TS2589`, the recursive call is not a tail call. It must be the whole false branch.'
checks:
  - name: The deep recursion type-checks without TS2589
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit --strict deep.ts && echo clean
    expect: clean
  - name: It prints the length literal
    run: cd /home/learner/lab/recursive-and-variadic-types && node deep.ts
    expect: '300'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > deep.ts <<'EOF'
  type Repeat<T, N extends number, Acc extends T[] = []> =
    Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>

  const len: Repeat<0, 300>["length"] = 300
  console.log(len)
  EOF
  tsc --noEmit --strict deep.ts
  node deep.ts
```
