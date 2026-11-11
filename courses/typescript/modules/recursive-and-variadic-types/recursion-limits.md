---
id: recursion-limits
title: "Recursion limits"
summary: "A recursive conditional type can compute — count, build a tuple, walk a structure — but the compiler caps how deep it will recurse before it gives up with `TS2589: Type instantiation is excessively deep and possibly infinite`. The cap is generous for a *tail-recursive* type, where the recursive call is the entire branch, and far smaller for one that wraps the recursive call in more type. This lesson builds a type that recurses, pushes it until it hits `TS2589`, and shows the one structural change — making the recursion a tail call — that lets the same logic reach roughly twenty times deeper."
minutes: 26
objectives:
  - "Build a tail-recursive conditional type that accumulates a tuple"
  - "Trigger `TS2589` by recursing past the depth cap"
  - "Read the depth cap: a tail-recursive type reaches the high hundreds"
  - "Recognise a non-tail recursion and why it hits the cap far sooner"
  - "Restructure a recursive type into a tail call so it recurses further"
sources:
  - title: "TypeScript 4.5 release notes: Tail-recursion elimination on conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html#tail-recursion-elimination-on-conditional-types
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript 4.1 release notes: Recursive conditional types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html#recursive-conditional-types
    kind: reference
    note: "The release that let a conditional type refer to itself in a branch. This lesson lives on top of that feature; the note explains the deferral rules that make it work."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: docs
    note: "The `Acc[\"length\"]` lookup that drives the counter is an indexed access type. This is the reference for that `T[K]` syntax, covered in full in an earlier module."
---

## A type that counts

A recursive conditional type can compute. Here is one that builds a tuple of `N` copies of `T`, by appending to an accumulator until the accumulator's length reaches `N`:

```text
type Repeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>
```

Read it as a loop. `Acc` starts empty. Each step asks: is `Acc["length"]` equal to `N` yet? If yes, stop and return `Acc`. If no, recurse with one more `T` spread into the accumulator. The recursion is the engine. Reveal what it produces for a small `N` by forcing an assignability error — assign a `string` to the computed type and read what the compiler says was expected:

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

`Repeat<0, 3>` computed to `[0, 0, 0]` — the error prints the expected type, which is the result. The recursion ran three times and stopped. This error-probe trick is how you read a computed type without a `.d.ts` file: ask for something it is not, and the message tells you what it is.

## Pushing it until it breaks

The recursion is not unlimited. Ask for a tuple of 1000 and the compiler refuses:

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

`TS2589` is the compiler protecting itself. A recursive type could, if you wrote it wrong, recurse forever and hang the compiler, so there is a hard cap on how many times one instantiation may nest. At `Repeat<0, 1000>` the counter blows past it. The message is blunt — "excessively deep and possibly infinite" — and it points at the instantiation that went too far.

Back off by one and it compiles. `Repeat<0, 999>` is fine, and you can even read its length back as the literal `999`:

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

So the cap for this type sits right at 1000: 999 levels of recursion succeed, the 1000th trips the limiter. That is a lot of depth — and you only get it because of how this type is shaped.

```quiz
id: rl-ts2589
question: "What does `TS2589: Type instantiation is excessively deep and possibly infinite` mean?"
options:
  - text: "A recursive type recursed past the compiler's depth cap, which guards against a type that might never terminate"
    correct: true
  - "The type has a syntax error"
  - "The program will crash at runtime"
  - "The type is correct but slow"
explain: "`TS2589` is a safety limit. A recursive conditional type that nests too deeply is stopped, because the compiler cannot tell a very deep recursion from an infinite one. It is a compile-time guard, not a runtime error."
```

## Tail calls reach deeper

Why does `Repeat` get to 999? Because its recursive call is a **tail call** — the recursive reference `Repeat<T, N, [...Acc, T]>` is the *entire* false branch, with no further work wrapped around it. The compiler recognises this shape and optimises it, reusing one stack frame instead of nesting a new one each step. That optimisation is what buys the high limit.

Break the tail call and the limit collapses. This version wraps the recursive call inside a tuple — `[T, ...BadRepeat<...>]` — so the result of the recursion must still be spread into an outer tuple. That is no longer a tail call:

```console runnable
$ cat > nontail.ts <<'EOF'
type BadRepeat<T, N extends number, Acc extends T[] = []> =
  Acc["length"] extends N ? Acc : [T, ...BadRepeat<T, N, [...Acc, T]>]

type X = BadRepeat<0, 500>
const x: X = []
EOF

$ tsc --noEmit nontail.ts
nontail.ts(3,10): error TS2589: Type instantiation is excessively deep and possibly infinite.
nontail.ts(4,7): error TS2322: Type '[]' is not assignable to type '[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, ...any[]]'.
  Source has 0 element(s) but target requires 49.
```

Asking for only 500 already fails — and the second error is the tell. It says the target tuple "requires 49" elements: the non-tail version gave up around depth 49, roughly twenty times sooner than the tail-recursive one reached. The only difference between the two types is whether the recursive call stands alone or sits inside `[T, ...]`. That structural detail is worth hundreds of levels of depth.

The lesson: when a recursive type needs to go deep, make the recursion a tail call — thread the growing result through an accumulator type parameter (like `Acc`) and return it at the base case, rather than building the result up around each recursive call on the way back out.

```quiz
id: rl-tail-call
question: "What makes `Repeat`'s recursion a tail call that reaches ~1000, while `BadRepeat` stops near 50?"
options:
  - text: "In `Repeat` the recursive call is the whole branch; in `BadRepeat` it sits inside `[T, ...]`, so more type wraps each step"
    correct: true
  - "`Repeat` uses a shorter type-parameter name"
  - "`BadRepeat` has a syntax error"
  - "`Repeat` runs at runtime and `BadRepeat` does not"
explain: "Tail-recursion elimination applies only when the recursive reference is the entire branch, with nothing wrapped around it. `Repeat` qualifies and gets the high cap; `BadRepeat` wraps the call in a tuple, so each step nests and the limit arrives far sooner."
```

```mistakes
- **Treating `TS2589` as a bug in your type.** It usually means the type is correct but recurses too deep, or is accidentally non-tail. Restructure it as a tail call before assuming the logic is wrong.
- **Wrapping the recursive call in more type for no reason.** `[T, ...Recur<...>]` forfeits tail-recursion elimination. Thread the result through an accumulator parameter and return the accumulator at the base case instead.
- **Forgetting the base case.** A conditional with no terminating branch recurses until `TS2589` every time. The `Acc["length"] extends N ? Acc : ...` shape *is* the base case — the true branch stops.
- **Relying on the exact number 1000.** It is the current cap for a simple tail-recursive type, not a promised constant. Design types that recurse in the low hundreds at most; needing thousands of levels is a sign to rethink the approach.
```

## Practice

```task
id: rl-fixed-length
title: Build a fixed-length tuple type by recursion
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `five.ts` with the tail-recursive `type Repeat<T, N extends number, Acc extends T[] = []> = Acc["length"] extends N ? Acc : Repeat<T, N, [...Acc, T]>`, then a `const zeros: Repeat<0, 5>` assigned exactly `[0, 0, 0, 0, 0]`, and print its length:

  ```
  5
  ```

  If you give `zeros` the wrong number of elements, the type rejects it — that is the point. The recursion computed the required length into the type.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The recursive call `Repeat<T, N, [...Acc, T]>` must be the whole false branch — that keeps it a tail call.'
  - '`Repeat<0, 5>` is the tuple type `[0, 0, 0, 0, 0]`; assign exactly five zeros.'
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
  Still in `~/lab/recursive-and-variadic-types`, write `deep.ts` with the same tail-recursive `Repeat`, then read the length of `Repeat<0, 300>` back as a literal and print it:

  ```
  const len: Repeat<0, 300>["length"] = 300
  console.log(len)
  ```

  This must type-check clean — proof that a tail-recursive type reaches 300 levels, a depth the wrapped `[T, ...Recur]` form gives up on near 50. The output is:

  ```
  300
  ```
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Reuse the exact tail-recursive `Repeat` from the previous task.'
  - 'Annotate `len` with `Repeat<0, 300>["length"]` and assign `300`.'
  - 'If you get `TS2589`, your recursive call is not a tail call — it must be the whole branch.'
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
