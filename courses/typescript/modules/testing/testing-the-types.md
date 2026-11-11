---
id: testing-the-types
title: "Testing the types"
summary: "A test that calls your code checks what it does at runtime; a type test checks what its types say at compile time, and the two catch different bugs. This lesson turns on Vitest's experimental type-testing mode with `--typecheck` and a project `tsconfig.json`, asserts the shape of values and functions with `expectTypeOf` and its navigators (`toEqualTypeOf`, `toExtend`, `.parameters`, `.returns`), reads a `TypeCheckError` when a claim is wrong, and places `assertType` and the external `tsd` tool next to it — so the generic you worked hard on in [[conditional-types]] stays the type you meant even after someone edits it."
minutes: 26
objectives:
  - "Turn on Vitest type testing with `--typecheck` and a project `tsconfig.json`"
  - "Assert a value or function's type with `expectTypeOf` and `toEqualTypeOf`"
  - "Navigate a type with `.parameters`, `.returns`, `toExtend` and `not`"
  - "Read a type-test failure: the `TypeCheckError` and the source line it points at"
  - "Place `assertType` and the external `tsd` tool, and know what type tests cannot do"
sources:
  - title: "Vitest: Testing Types"
    url: https://vitest.dev/guide/testing-types.html
  - title: "Vitest: expectTypeOf API"
    url: https://vitest.dev/api/expect-typeof.html
  - title: "tsd: check TypeScript type definitions"
    url: https://github.com/tsdjs/tsd
resources:
  - title: "Vitest: assertType"
    url: https://vitest.dev/api/assert-type.html
    kind: reference
    note: "The other assertion form — `assertType<T>(value)` fails to compile if `value` is not assignable to `T`. Shorter than `expectTypeOf` when all you want is an assignability check."
  - title: "Vitest: typecheck configuration"
    url: https://vitest.dev/config/#typecheck
    kind: reference
    note: "The `typecheck` config block: which files are collected (`*.test-d.ts` by default), which `tsconfig` is used, and the `checker` option. The lookup for wiring type tests into a real project."
---

## Why test a type

A runtime test proves your code produces the right value. It cannot prove your code has the right *type*, because by the time the test runs the types are gone — erased. Most of the time that is fine: the type checker already ran, and if the types were wrong the build would have failed. But some types are themselves small programs — a generic that maps one shape to another, a conditional type that picks a branch, the inferred return of a complex function. Those can silently drift. Someone widens a parameter, an `any` creeps in, an inference collapses to `unknown`, and nothing fails, because the type still *compiles* — it is just no longer the type you meant.

A **type test** pins that down. It is a check that runs at type-checking time and fails the build when a type stops matching what you asserted. It is the regression test for your type-level work from modules like [[conditional-types]], [[mapped-types]] and [[type-level-programming]] — the place you write down "this generic, given this input, must produce exactly this type," so a later edit that breaks it is a red test and not a surprise in a consumer's editor.

Vitest has this built in, as an experimental mode. You do not run the assertions — the compiler does.

## Turning it on

Type tests live in files named `*.test-d.ts` (the `-d` for "types"), and they run under `vitest --typecheck`. That flag changes what Vitest does: instead of executing the files, it hands them to `tsc` and reports the type errors as test failures. Because it drives a real `tsc`, it needs a `tsconfig.json` to know your compiler settings.

Write a module, a type test beside it, and the config:

```console runnable
$ mkdir -p ~/lab/testing/types

$ cd ~/lab/testing/types

$ cat > user.ts <<'EOF'
export type User = { id: number; name: string }

export function makeUser(id: number, name: string): User {
  return { id, name }
}

export function firstId<T extends { id: number }>(xs: T[]): number | undefined {
  return xs[0]?.id
}
EOF

$ cat > user.test-d.ts <<'EOF'
import { expectTypeOf, test } from "vitest"
import { makeUser, firstId, type User } from "./user.ts"

test("makeUser has the right shape", () => {
  expectTypeOf(makeUser).toBeFunction()
  expectTypeOf(makeUser).parameters.toEqualTypeOf<[number, string]>()
  expectTypeOf(makeUser).returns.toEqualTypeOf<User>()
})

test("firstId can be undefined", () => {
  expectTypeOf(firstId([{ id: 1 }])).toEqualTypeOf<number | undefined>()
})
EOF

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "strict": true,
    "noEmit": true,
    "module": "preserve",
    "allowImportingTsExtensions": true
  },
  "include": ["**/*.ts"]
}
EOF
```

Now run the type checker over them:

```console
$ vitest run --typecheck

Testing types with tsc and vue-tsc is an experimental feature.
Breaking changes might not follow SemVer, please pin Vitest's version when using it.

 RUN  v4.1.12 ~/lab/testing/types

 Test Files  1 passed (1)
      Tests  2 passed (2)
Type Errors  no errors
   Start at  14:25:31
   Duration  2.48s (transform 0ms, setup 0ms, import 0ms, tests 0ms, environment 0ms, typecheck 2.30s)
```

Three things in that report are new. The banner at the top is Vitest telling you this mode is experimental — the advice to **pin your Vitest version** is real: the type-testing output format and matchers can change between minor releases, so a project that relies on them should fix the version. The **`Type Errors  no errors`** line is the one that matters here — it counts type errors across the collected files, and zero is a pass. And the `Duration` ends in `typecheck 2.30s`: almost all the time is `tsc` compiling, because that is what this mode really does.

Forget the `tsconfig.json` and Vitest cannot start the checker at all — it reports `TypeScript compiler returned help text instead of type checking results. This usually means the tsconfig file was not found.` A type test without a config is not a failing test; it is a test that never ran.

```quiz
id: ttt-what-runs
question: "Under `vitest run --typecheck`, what actually checks the assertions in a `*.test-d.ts` file?"
options:
  - text: "`tsc` — Vitest hands the files to the TypeScript compiler and reports its type errors as failures"
    correct: true
  - "The test functions execute and throw if a type is wrong"
  - "Vitest compares the types against a snapshot file it stored earlier"
  - "ESLint's type-aware rules flag the mismatches"
explain: "Type-testing mode does not execute the file. It runs a real `tsc` over the collected `*.test-d.ts` files (which is why it needs a `tsconfig.json`) and turns each type error into a failed test. The `test` wrapper is only there to group and name the assertions."
```

## expectTypeOf and its navigators

`expectTypeOf` is the type-level cousin of `expect`. It takes a value (or a type argument) and gives you an object of **type matchers** — every one of which is checked by the compiler, not at runtime. The matcher most worth knowing is `toEqualTypeOf<T>()`: it holds only when the two types are *exactly* equal, in both directions.

You rarely wrap the value directly; you **navigate** to the part you want to assert. `expectTypeOf(fn).returns` is the function's return type, `.parameters` is its parameter list as a tuple, `.toBeFunction()` checks it is callable at all. For object types there is `.toHaveProperty("key")`, and to check that one type is assignable to (a subtype of) another — rather than exactly equal — there is `toExtend`:

```text
expectTypeOf<{ id: number; name: string }>().toExtend<{ id: number }>()
expectTypeOf<{ id: number }>().not.toEqualTypeOf<{ id: number; name: string }>()
```

The first holds because the larger type *extends* (is assignable to) the smaller one. The second uses `.not` — every matcher can be negated — to assert the two are not equal, which they are not, since one has an extra property. The distinction between `toEqualTypeOf` (exactly this type) and `toExtend` (at least this type) is the same distinction as equality versus assignability from [[assignability-and-variance]], and choosing the wrong one is the most common way a type test passes when it should fail.

```quiz
id: ttt-equal-vs-extend
question: "You want to assert that a function returns *exactly* `{ id: number }` and not a wider or narrower type. Which matcher?"
options:
  - text: "`expectTypeOf(fn).returns.toEqualTypeOf<{ id: number }>()`"
    correct: true
  - "`expectTypeOf(fn).returns.toExtend<{ id: number }>()`"
  - "`expectTypeOf(fn).returns.toHaveProperty(\"id\")`"
  - "`expectTypeOf(fn).toBeFunction()`"
explain: "`toEqualTypeOf` requires exact, bidirectional equality. `toExtend` only checks assignability, so a return type of `{ id: number; name: string }` would still pass it. `toHaveProperty` and `toBeFunction` are even looser — they would miss most shape changes."
```

## Reading a failure

Make a claim that is wrong on purpose — assert that `makeUser` returns a `string` when it returns a `User`:

```console
$ cat > wrong.test-d.ts <<'EOF'
import { expectTypeOf, test } from "vitest"
import { makeUser } from "./user.ts"

test("a wrong type claim", () => {
  expectTypeOf(makeUser).returns.toEqualTypeOf<string>()
})
EOF

$ vitest run --typecheck wrong.test-d.ts

 ❯  TS  wrong.test-d.ts (1 test | 1 failed)
   × a wrong type claim

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  wrong.test-d.ts > a wrong type claim
TypeCheckError: Type 'string' does not satisfy the constraint '{ … "Expected string, Actual never" … }'.
 ❯ wrong.test-d.ts:5:48
      3|
      4| test("a wrong type claim", () => {
      5|   expectTypeOf(makeUser).returns.toEqualTypeOf<string>()
       |                                                ^
      6| })

 Test Files  1 failed (1)
      Tests  1 failed (1)
Type Errors  1 failed
```

The failure is a **`TypeCheckError`**, not an `AssertionError` — it came from the compiler. The message is unusual: `expectTypeOf` works by making a wrong assertion a *constraint violation*, so the error reads "Type 'string' does not satisfy the constraint ...", and the constraint object encodes the mismatch in its text (the real output is long and has been trimmed here with `…`). You do not read that object closely. You read two things: the `×` line naming the failed test, and `wrong.test-d.ts:5:48` with the caret under the exact assertion. `Type Errors  1 failed` in the summary confirms a type test, not a runtime test, broke.

## assertType, and tsd

`expectTypeOf` is the expressive tool. When all you want is "this value is assignable to this type," `assertType<T>(value)` is shorter — it is a compile error if `value` does not fit `T`, and nothing more:

```text
import { assertType } from "vitest"
const u = makeUser(1, "ada")
assertType<User>(u)        // fine
assertType<string>(u)      // type error: User is not assignable to string
```

Outside Vitest, the established tool for the same job is **`tsd`** — it runs its own `tsc` over `*.test-d.ts` files with helpers like `expectType` and `expectError`, and is what many published libraries use to test their shipped `.d.ts` files. It is not installed in this course, and you do not need both: if you already run Vitest, its `--typecheck` mode covers the same ground without a second tool. Reach for `tsd` when a package tests only its types and does not otherwise use Vitest.

## What type tests cannot do

Keep the boundary clear. A type test runs at **compile time** and sees only types — it cannot check a value's runtime behaviour, so it never replaces the ordinary tests from the rest of this module; it sits beside them. It is slower than a normal test file, because every run is a full `tsc` pass. And `toEqualTypeOf` is strict in ways that occasionally surprise — an `interface` and an identical `type` alias can compare unequal, and so can two types that differ only by a `readonly` modifier. When a comparison fails and you are sure the types are "the same," check for exactly those differences before assuming a bug in your code.

```mistakes
- **Running type tests without `--typecheck`.** Plain `vitest run` executes `*.test-d.ts` files like any other test. The `expectTypeOf` calls do nothing at runtime, so every assertion "passes" and the file proves nothing. The flag is what makes the compiler the judge.
- **No `tsconfig.json` in the project.** Type-testing mode drives a real `tsc` and needs its config. Without one Vitest cannot start the checker and reports that it got help text instead of results — a setup error, not a passing run.
- **Using `toExtend` where you meant `toEqualTypeOf`.** `toExtend` only checks assignability, so a wider type slips through. If you mean "exactly this type," use `toEqualTypeOf`.
- **Not pinning the Vitest version.** The mode is experimental; matcher names and output can change between minors. A project that relies on type tests should pin the version, as the banner says.
- **Treating a type test as a runtime test.** It checks types, never values. `makeUser` could return the wrong *object* and a type test would still pass. You need both kinds of test.
```

## Practice

```task
id: ttt-pin-a-return-type
title: Pin a generic function's return type
goal: |
  Work in `~/lab/testing/typecheck`. A module `box.ts` exports `wrap<T>(value: T): { value: T }`. Write a type test `box.test-d.ts` that asserts, with `expectTypeOf`, that `wrap("hi")` has the type `{ value: string }` exactly, and that `wrap` is a function.

  Running `vitest run --typecheck` must report the type test passing with no type errors.
setup: |
  mkdir -p /home/learner/lab/testing/typecheck
  cd /home/learner/lab/testing/typecheck
  cat > box.ts <<'EOF'
  export function wrap<T>(value: T): { value: T } {
    return { value }
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "noEmit": true,
      "module": "preserve",
      "allowImportingTsExtensions": true
    },
    "include": ["**/*.ts"]
  }
  EOF
hints:
  - 'Type-test files end in `.test-d.ts` and import `expectTypeOf` from `"vitest"`.'
  - 'Assert exact equality with `expectTypeOf(wrap("hi")).toEqualTypeOf<{ value: string }>()`.'
  - 'Run `vitest run --typecheck`; the pass line to look for is `Type Errors  no errors`.'
checks:
  - name: The type test passes with no type errors
    run: 'cd /home/learner/lab/testing/typecheck && NO_COLOR=1 vitest run --typecheck 2>&1 | grep -qE "Type Errors +no errors" && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/typecheck
  cat > box.test-d.ts <<'EOF'
  import { expectTypeOf, test } from "vitest"
  import { wrap } from "./box.ts"

  test("wrap preserves the value type", () => {
    expectTypeOf(wrap).toBeFunction()
    expectTypeOf(wrap("hi")).toEqualTypeOf<{ value: string }>()
  })
  EOF
  vitest run --typecheck
```

```task
id: ttt-catch-a-wrong-type
title: Catch a type that is too wide
goal: |
  Still in `~/lab/testing/typecheck`, add `ids.ts` exporting `ids(xs: { id: number }[]): number[]`. Write `ids.test-d.ts` asserting with `expectTypeOf` that `ids([{ id: 1 }])` is exactly `number[]` — and `.not.toEqualTypeOf` any `number | undefined`, proving the result is never undefined.

  `vitest run --typecheck` must pass.
setup: |
  mkdir -p /home/learner/lab/testing/typecheck
  cd /home/learner/lab/testing/typecheck
  cat > ids.ts <<'EOF'
  export function ids(xs: { id: number }[]): number[] {
    return xs.map((x) => x.id)
  }
  EOF
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "noEmit": true,
      "module": "preserve",
      "allowImportingTsExtensions": true
    },
    "include": ["**/*.ts"]
  }
  EOF
hints:
  - 'Assert the exact type with `toEqualTypeOf<number[]>()`.'
  - 'Negate a matcher with `.not`, e.g. `expectTypeOf(...).not.toEqualTypeOf<(number | undefined)[]>()`.'
  - 'A passing type run prints `Type Errors  no errors`.'
checks:
  - name: The ids type test passes
    run: 'cd /home/learner/lab/testing/typecheck && NO_COLOR=1 vitest run --typecheck ids.test-d.ts 2>&1 | grep -qE "Type Errors +no errors" && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/typecheck
  cat > ids.test-d.ts <<'EOF'
  import { expectTypeOf, test } from "vitest"
  import { ids } from "./ids.ts"

  test("ids returns a plain number array", () => {
    expectTypeOf(ids([{ id: 1 }])).toEqualTypeOf<number[]>()
    expectTypeOf(ids([{ id: 1 }])).not.toEqualTypeOf<(number | undefined)[]>()
  })
  EOF
  vitest run --typecheck ids.test-d.ts
```
