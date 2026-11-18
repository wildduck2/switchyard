---
id: testing-types
title: "Testing types"
summary: "A type-level program is code, and code needs tests, but you cannot call `expect(...)` on a type at runtime, because types do not exist then. The test has to run where the type exists, at compile time. This lesson builds the two helpers that type tests are made of. `Equal<X, Y>` resolves to `true` only when two types are identical, and `Expect<T extends true>` turns a `false` into a compile error. The lesson writes a passing suite and a failing one, and explains the odd function-type shape of `Equal` by the case that it exists to catch, `any`. It ends with `@ts-expect-error` for the other kind of test, which asserts that some code must not type-check."
minutes: 26
objectives:
  - "Explain why a type-level test must run at compile time, not runtime"
  - "Write `Equal<X, Y>` and `Expect<T extends true>`, and read the silence of a passing suite"
  - "Turn a wrong computed type into a `TS2344` compile error"
  - "Know why `Equal` uses the `(<T>() => ...)` form, which tells `any` apart from a real type"
  - "Assert that code must fail to compile with `@ts-expect-error`"
sources:
  - title: "TypeScript Handbook: Generics (Generic Constraints)"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript 3.9 Release Notes: // @ts-expect-error Comments"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-9.html#-ts-expect-error-comments
    kind: reference
    note: "The directive that makes a negative type test possible. The notes explain that it suppresses the error on the next line, and that the compiler reports the directive as unnecessary when that line has no error. It is the reference for the second half of this lesson."
  - title: "TypeScript Handbook: Everyday Types (any)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
    kind: docs
    note: "The handbook says that a value of type `any` can be assigned to or from a value of any type. That is why a simple equality check cannot tell `any` apart from the type it stands in for, and why `Equal` needs its unusual shape."
---

## A test that runs at compile time

The arithmetic and parsing types from the last lessons are real programs, and real programs regress. If you change `Add`, you want to know at once whether `Add<2, 3>` stopped being `5`. But you cannot write `expect(Add<2, 3>).toBe(5)`, because there is no `Add<2, 3>` value at runtime, only a type that was erased. A type-level test has to run in the one place where the type still exists, during type checking. The tool is a pair of small helper types.

The first is `Equal<X, Y>`, which resolves to `true` only when `X` and `Y` are the same type. The second is `Expect<T extends true>`, which accepts its argument only if it is `true`, so feeding it a `false` is a compile error. Together they turn "these two types should be equal" into something the compiler checks:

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

`tsc` prints nothing, and that silence is the passing suite. `Expect<Equal<Add<2, 3>, 5>>` and `Expect<Equal<string, string>>` both held, so there was nothing to report. The `console.log` is there only to show that the file is otherwise an ordinary program. The real assertions are the `type t0` and `type t1` lines, and they passed by not producing an error.

## A failing assertion is a compile error

Now break one. This file claims that `Add<2, 3>` is `6`:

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

`Equal<Add<2, 3>, 6>` resolved to `false`, because `5` is not `6`. `Expect<false>` breaks the constraint `T extends true`, and the compiler reports `TS2344`. The position `(12,18)` points at the argument of `Expect` on the line of the failing assertion. That is a failing test, reported when you compile, with no test runner and no runtime. The message says only that `false` does not satisfy `true`, and it does not say which side was wrong. Finding that is up to you, one of the costs of type-level code that the keeping-it-maintainable lesson covers.

```quiz
id: tt-silence
question: "In a type-test file, what does a clean `tsc` run (no errors) mean?"
options:
  - text: "Every `Expect<...>` assertion held, because a failed assertion would have been an error"
    correct: true
  - "The assertions were skipped, because types are erased before checking"
  - "The file has no type tests in it, because `tsc` reports every test that it runs"
  - "The tests passed at runtime, because `tsc` runs the file"
explain: "`Expect<T extends true>` produces an error only when `T` is not `true`. If the file compiles without errors, every assertion was `true`, and there is nothing to print. The silence of the compiler is the passing suite."
```

## Why `Equal` has that strange shape

`Equal` looks needlessly complicated. Why not a two-way `extends` check, such as `[X] extends [Y] ? ([Y] extends [X] ? true : false) : false`? The tuple brackets stop the check from distributing over a union, but the check still cannot tell `any` apart from other types. `any` is assignable to and from `string`, so this version says that `any` equals `string`. That false pass would let real bugs through your tests. The `(<T>() => T extends X ? 1 : 2)` form compares the two types inside identical generic functions, which is strict enough to separate `any` from a concrete type. This file checks the dangerous case:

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

The position `(7,17)` points at `Equal<any, string>`, which is `false`, so the helper refuses to call `any` equal to `string`. That is the case that you want a type test to catch. A type that has decayed to `any` without anyone noticing is one of the most common type-level regressions, and the tuple version would pass it. The odd function-type shape is the cost of catching it, and type-testing libraries use this form or a variant of it.

## Asserting that something must not compile

The tests so far assert that a type is a certain value. The other half of testing a type-level API is asserting that a misuse fails, for instance that `BuildTuple<"3">` is rejected. `Equal` cannot express "this is an error." You need `@ts-expect-error`, a comment directive that passes only if the next line has a compile error, and that is itself an error if the line type-checks:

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

`tsc` prints nothing. `BuildTuple<"3">` is an error, because `"3"` does not satisfy `N extends number`, and `@ts-expect-error` expects that error, so it cancels it out. If `BuildTuple` changed to accept a string, the line would stop failing, and `tsc` would report `TS2578`, an unused `@ts-expect-error` directive, which tells you that the negative test no longer holds. The directive tests that the constraint still applies. Prefer it over `@ts-ignore`, which hides an error if there is one but stays silent when the line is fine, so it cannot test anything.

```quiz
id: tt-expect-error
question: "What does `// @ts-expect-error` on the line above a type assert?"
options:
  - text: "That the next line has a compile error, because the directive is itself an error when that line type-checks"
    correct: true
  - "That the next line is ignored in every case, because the directive turns off checking for it"
  - "That the next line throws at runtime, because the directive marks the line for a runtime check"
  - "That the next line is deprecated, because the directive works like a JSDoc tag"
explain: "`@ts-expect-error` is a negative test. It passes only when the following line has an error, and it reports `TS2578` when the line is fine. `@ts-ignore` differs, because it hides an error if there is one and never complains when there is none, so it asserts nothing."
```

```mistakes
- **Writing `Equal` as a two-way `extends`.** `[X] extends [Y] ? ([Y] extends [X] ? true : false) : false` gives `true` for `Equal<any, string>`, so a type that decayed to `any` passes your tests. Without the brackets, the check distributes over unions and gives `boolean` for `Equal<1 | 2, 1>`. Use the `(<T>() => ...)` form, which tells `any` apart.
- **Expecting a failing type test to show up at runtime.** A type test never runs at runtime. It fails by making `tsc` report `TS2344`, and `node` runs a file with a failing assertion without complaint, because it strips the types without checking them. CI must run `tsc --noEmit` for the tests to mean anything.
- **Using `@ts-ignore` for a negative test.** `@ts-ignore` hides an error if there is one but says nothing when the line is fine, so it cannot detect that a misuse stopped being rejected. `@ts-expect-error` is the directive that fails when the expected error disappears.
- **Leaving the test files out of the type check.** An `Expect` line is checked whether or not anything references it, but only when `tsc` compiles that file. If the `tsconfig.json` that CI uses does not include the test files, the assertions never run.
```

## Practice

```task
id: tt-suite
title: Write a passing type-test suite
goal: |
  Work in `~/lab/type-level-programming`. Write `suite.ts` with the `Equal` and `Expect` helpers and the `BuildTuple` and `Add` types from the type-level-arithmetic lesson. Add two passing assertions, `Expect<Equal<Add<4, 5>, 9>>` and `Expect<Equal<Add<0, 7>, 7>>`, and a `console.log("ok")` so that the file runs. If either sum is wrong, `Expect` turns it into a compile error.

  `suite.ts` must type-check under `strict`. The check looks for `Expect<Equal`, and the output of `node suite.ts` must be exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Copy the `Equal` helper exactly, including the `(<T>() => T extends X ? 1 : 2)` form.'
  - '`Expect<T extends true> = T` fails when its argument is `false`.'
  - 'Both `Add<4, 5>` and `Add<0, 7>` must equal the right number for the file to compile.'
checks:
  - name: The type-test suite type-checks under strict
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
  Work in `~/lab/type-level-programming`. Write `neg.ts` with the `BuildTuple` type, and use `@ts-expect-error` to assert that `BuildTuple<"5">`, a string count, is rejected. Also define a working `type Good = BuildTuple<2>`, and print a value of type `Good["length"]` so that the file runs. The file type-checks only if `BuildTuple<"5">` is an error that `@ts-expect-error` cancels.

  `neg.ts` must type-check under `strict`. The check looks for `@ts-expect-error`, and the output of `node neg.ts` must be exactly:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Put `// @ts-expect-error` on the line directly above `type Bad = BuildTuple<"5">`.'
  - 'If `BuildTuple<"5">` did not fail, `@ts-expect-error` would be an error itself. That is the test.'
  - 'Annotate `const g: Good["length"] = 2`, and print `g`.'
checks:
  - name: The file type-checks, so the expected error was present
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
