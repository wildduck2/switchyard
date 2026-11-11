---
id: testing-types
title: "Testing types"
summary: "A type-level program is code, and code needs tests — but you cannot call `expect(...)` on a type at runtime, because types do not exist then. The test has to run where the type does: at compile time. This lesson builds the two helpers the whole ecosystem uses — `Equal<X, Y>` that resolves to `true` only when two types are identical, and `Expect<T extends true>` that turns a `false` into a compile error — writes a passing suite and a failing one, explains the strange function-type shape of `Equal` by the one case it exists to catch (`any`), and adds `@ts-expect-error` for the other kind of test: asserting that some code must *not* type-check."
minutes: 26
objectives:
  - "Explain why a type-level test must run at compile time, not runtime"
  - "Write `Equal<X, Y>` and `Expect<T extends true>` and read a passing suite's silence"
  - "Turn a wrong computed type into a `TS2344` compile error"
  - "Know why `Equal` uses the `(<T>() => ...)` form: to tell `any` from a real type"
  - "Assert that code must fail to compile with `@ts-expect-error`"
sources:
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript 3.9 release notes: @ts-expect-error comments"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-9.html#-ts-expect-error-comments
    kind: reference
    note: "The directive that makes a negative type test possible: it asserts the next line has an error and itself errors if the line is actually fine. The reference for the second half of this lesson."
  - title: "TypeScript Handbook: The any type"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
    kind: docs
    note: "Why `Equal` needs its unusual shape — `any` is assignable to and from everything, so a naive equality check cannot tell `any` apart from the type it is pretending to be."
---

## A test that runs at compile time

The arithmetic and parsing types from the last lessons are real programs, and real programs regress. Change `Add` and you want to know immediately if `Add<2, 3>` stopped being `5`. But you cannot write `expect(Add<2,3>).toBe(5)` — there is no `Add<2,3>` value at runtime, only a type that was erased. A type-level test has to run in the one place the type is still alive: during type-checking. The tool is a pair of tiny helper types.

The first is `Equal<X, Y>`, which resolves to `true` only when `X` and `Y` are the same type. The second is `Expect<T extends true>`, which accepts its argument only if it is `true` — so feeding it a `false` is a compile error. Together they turn "these two types should be equal" into something the compiler checks:

```console runnable
$ mkdir -p ~/lab/type-level-programming

$ cd ~/lab/type-level-programming

$ cat > tests.ts <<'EOF'
type Equal<X, Y> =
  (<T>() => T extends X ? 1 : 2) extends (<T>() => T extends Y ? 1 : 2)
    ? true
    : false
type Expect<T extends true> = T

type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>
type Add<A extends number, B extends number> =
  [...BuildTuple<A>, ...BuildTuple<B>]["length"]

type t0 = Expect<Equal<Add<2, 3>, 5>>
type t1 = Expect<Equal<string, string>>
console.log("type tests passed")
EOF

$ tsc --noEmit tests.ts

$ node tests.ts
type tests passed
```

`tsc` is silent and exits clean. That silence *is* the passing suite — `Expect<Equal<Add<2, 3>, 5>>` and `Expect<Equal<string, string>>` both held, so there was nothing to report. The `console.log` runs only to show the file is otherwise an ordinary program; the real assertions are the two `type t = Expect<...>` lines, and they passed by not being an error.

## A failing assertion is a compile error

Now break one. Claim `Add<2, 3>` is `6`:

```console runnable
$ cat > fail.ts <<'EOF'
type Equal<X, Y> =
  (<T>() => T extends X ? 1 : 2) extends (<T>() => T extends Y ? 1 : 2)
    ? true
    : false
type Expect<T extends true> = T

type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>
type Add<A extends number, B extends number> =
  [...BuildTuple<A>, ...BuildTuple<B>]["length"]

type t0 = Expect<Equal<Add<2, 3>, 6>>
EOF

$ tsc --noEmit fail.ts
fail.ts(12,18): error TS2344: Type 'false' does not satisfy the constraint 'true'.
```

`Equal<Add<2, 3>, 6>` resolved to `false` because `5` is not `6`. `Expect<false>` violates the constraint `T extends true`, and the compiler reports `TS2344` on that exact line. That is a failing test, surfaced the moment you compile — no runner, no runtime, just `tsc`. The error message is blunt (`Type 'false' does not satisfy the constraint 'true'`) and does not say *which* side was wrong; locating that is on you, which is one real cost of type-level testing covered in the next lesson.

```quiz
id: tt-silence
question: "In a type-test file, what does a clean `tsc` run (no errors) mean?"
options:
  - text: "Every `Expect<...>` assertion held — the passing suite is the absence of errors"
    correct: true
  - "The assertions were skipped because types are erased"
  - "The file has no type tests in it"
  - "The tests passed at runtime"
explain: "`Expect<T extends true>` produces an error only when `T` is not `true`. If the file compiles cleanly, every assertion was `true`. There is nothing to print — the silence of the compiler is the green suite."
```

## Why `Equal` has that strange shape

`Equal` looks needlessly complicated. Why not `type Equal<X, Y> = X extends Y ? (Y extends X ? true : false) : false`? Because that naive version cannot tell `any` apart from anything else — `any` is assignable to and from every type, so a bidirectional `extends` says `any` equals `string`, which is a lie that would let real bugs pass your tests. The `(<T>() => T extends X ? 1 : 2)` form compares the two types *inside an identical generic position*, which is strict enough to separate `any` from a concrete type. See it reject the dangerous case:

```console runnable
$ cat > anyeq.ts <<'EOF'
type Equal<X, Y> =
  (<T>() => T extends X ? 1 : 2) extends (<T>() => T extends Y ? 1 : 2)
    ? true
    : false
type Expect<T extends true> = T

type t = Expect<Equal<any, string>>
EOF

$ tsc --noEmit anyeq.ts
anyeq.ts(7,17): error TS2344: Type 'false' does not satisfy the constraint 'true'.
```

`Equal<any, string>` is `false` — the helper correctly refuses to call `any` equal to `string`. This is exactly the case you want a type test to catch: a type that has silently degraded to `any` is one of the most common type-level regressions, and a naive equality check would wave it through. The odd function-type shape is the price of catching it, which is why every type-testing library uses this exact form.

## Asserting that something must NOT compile

The tests so far assert a type *is* a certain value. The other half of testing a type-level API is asserting that a misuse *fails* — that `BuildTuple<"3">` is rejected, for instance. You cannot express "this is an error" with `Equal`; you need `@ts-expect-error`, a directive that passes only if the very next line really does have a compile error, and itself errors if the line unexpectedly type-checks:

```console runnable
$ cat > negative.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

// @ts-expect-error a string is not a valid count
type Bad = BuildTuple<"3">

type Good = BuildTuple<3>
const g: Good["length"] = 3
console.log(g)
EOF

$ tsc --noEmit negative.ts

$ node negative.ts
3
```

The file compiles clean. `BuildTuple<"3">` *is* an error — `"3"` does not satisfy `N extends number` — and `@ts-expect-error` expects exactly that, so it cancels the error out. If you fixed `BuildTuple` to somehow accept a string, the line would stop erroring and `@ts-expect-error` would then fire, telling you the negative test no longer holds. It is a test that the constraint still bites. (Prefer `@ts-expect-error` over `@ts-ignore`: the latter suppresses an error if present but stays silent when the line is fine, so it cannot test anything.)

```quiz
id: tt-expect-error
question: "What does `// @ts-expect-error` on the line above a type assert?"
options:
  - text: "That the next line has a compile error; if the line type-checks cleanly, `@ts-expect-error` itself becomes an error"
    correct: true
  - "That the next line should be ignored in all cases, error or not"
  - "That the next line will throw at runtime"
  - "That the next line is deprecated"
explain: "`@ts-expect-error` is a negative test: it passes only when the following line genuinely errors, and reports a problem when the line is unexpectedly fine. `@ts-ignore` differs — it suppresses an error if there is one but never complains when there isn't, so it asserts nothing."
```

```mistakes
- **Writing `type Equal` as a plain bidirectional `extends`.** `X extends Y ? Y extends X ? true : false : false` passes `Equal<any, string>` as `true`, so a type that decayed to `any` sails through your tests. Use the `(<T>() => ...)` form that distinguishes `any`.
- **Expecting a failing type test to print at runtime.** It does not run at runtime at all; it fails by making `tsc` report `TS2344`. Your CI must actually run the type-check (`tsc --noEmit`) for the tests to mean anything.
- **Using `@ts-ignore` for a negative test.** `@ts-ignore` hides an error if present but says nothing when the line is fine, so it cannot detect that a misuse *stopped* being rejected. `@ts-expect-error` is the one that fails when the expected error disappears.
- **Leaving assertion types unused and assuming they ran.** A `type t0 = Expect<...>` is evaluated during checking whether or not it is referenced, but keep the names distinct and the file under `tsc --noEmit` in CI — a type test that never gets compiled is a test that never runs.
```

## Practice

```task
id: tt-suite
title: Write a passing type-test suite
goal: |
  Work in `~/lab/type-level-programming`. Write `suite.ts` with the `Equal` and `Expect` helpers, then the `BuildTuple`/`Add` types from the arithmetic lesson. Add two passing assertions — `Expect<Equal<Add<4, 5>, 9>>` and `Expect<Equal<Add<0, 7>, 7>>` — and a `console.log("ok")` so the file runs:

  ```
  ok
  ```

  The file must type-check cleanly: if either sum is wrong, `Expect` turns it into a compile error.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Copy the `Equal` helper exactly, including the `(<T>() => T extends X ? 1 : 2)` form.'
  - '`Expect<T extends true> = T` — a `false` argument is the failure.'
  - 'Both `Add<4, 5>` and `Add<0, 7>` must equal the right number for the file to compile.'
checks:
  - name: The type-test suite compiles cleanly under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict suite.ts && echo clean
    expect: clean
  - name: It uses Equal and Expect
    run: cd /home/learner/lab/type-level-programming && grep -q 'Expect<Equal' suite.ts && echo ok
    expect: ok
  - name: The file runs
    run: cd /home/learner/lab/type-level-programming && node suite.ts
    expect: ok
solution: |
  cd ~/lab/type-level-programming
  cat > suite.ts <<'EOF'
  type Equal<X, Y> =
    (<T>() => T extends X ? 1 : 2) extends (<T>() => T extends Y ? 1 : 2)
      ? true
      : false
  type Expect<T extends true> = T

  type BuildTuple<N extends number, Acc extends unknown[] = []> =
    Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>
  type Add<A extends number, B extends number> =
    [...BuildTuple<A>, ...BuildTuple<B>]["length"]

  type t0 = Expect<Equal<Add<4, 5>, 9>>
  type t1 = Expect<Equal<Add<0, 7>, 7>>
  console.log("ok")
  EOF
  tsc --noEmit --strict suite.ts
  node suite.ts
```

```task
id: tt-negative
title: Assert a misuse is rejected
goal: |
  Still in `~/lab/type-level-programming`, write `neg.ts` with the `BuildTuple` type, then use `@ts-expect-error` to assert that `BuildTuple<"5">` (a string count) is rejected. Also define a working `type Good = BuildTuple<2>` and print its length so the file runs:

  ```
  2
  ```

  The file must compile cleanly — which only happens if `BuildTuple<"5">` genuinely errors and `@ts-expect-error` cancels it.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Put `// @ts-expect-error` on the line directly above `type Bad = BuildTuple<"5">`.'
  - 'If `BuildTuple<"5">` did NOT error, `@ts-expect-error` would itself fail — that is the test.'
  - 'Print `Good["length"]`-typed value `2`.'
checks:
  - name: The file compiles cleanly, so the expected error was present
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict neg.ts && echo clean
    expect: clean
  - name: It uses a ts-expect-error negative assertion
    run: cd /home/learner/lab/type-level-programming && grep -q '@ts-expect-error' neg.ts && echo ok
    expect: ok
  - name: The file runs
    run: cd /home/learner/lab/type-level-programming && node neg.ts
    expect: "2"
solution: |
  cd ~/lab/type-level-programming
  cat > neg.ts <<'EOF'
  type BuildTuple<N extends number, Acc extends unknown[] = []> =
    Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

  // @ts-expect-error a string is not a valid count
  type Bad = BuildTuple<"5">

  type Good = BuildTuple<2>
  const g: Good["length"] = 2
  console.log(g)
  EOF
  tsc --noEmit --strict neg.ts
  node neg.ts
```
