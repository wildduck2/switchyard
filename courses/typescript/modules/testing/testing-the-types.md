---
id: testing-the-types
title: "Testing the types"
summary: "A test that calls your code checks what it does at runtime, and a type test checks what its types say at compile time. The two catch different bugs. This lesson turns on the experimental type-testing mode of Vitest with `--typecheck` and a project `tsconfig.json`. It asserts the shape of values and functions with `expectTypeOf` and its navigators, such as `toEqualTypeOf`, `toExtend`, `.parameters` and `.returns`, and reads a `TypeCheckError` when a claim is wrong. It places `assertType` and the separate `tsd` tool next to it, so that a generic like the ones from [[conditional-types]] stays the type you meant even after someone edits it."
minutes: 26
objectives:
  - "Turn on Vitest type testing with `--typecheck` and a project `tsconfig.json`"
  - "Assert the type of a value or a function with `expectTypeOf` and `toEqualTypeOf`"
  - "Navigate a type with `.parameters`, `.returns`, `toExtend` and `not`"
  - "Read a failed type test, with the `TypeCheckError` and the source line that it points at"
  - "Place `assertType` and the separate `tsd` tool, and know what type tests cannot do"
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
    note: "`assertType<T>(value)` is the other assertion form. It fails to compile if `value` is not assignable to `T`, and it is shorter than `expectTypeOf` when all you want is a check of assignability."
  - title: "Vitest: typecheck configuration"
    url: https://vitest.dev/config/#typecheck
    kind: reference
    note: "The `typecheck` block of the config, with the files that it collects, `*.test-d.ts` by default, the `tsconfig` that it uses and the `checker` option. Read it to wire type tests into a real project."
---

## Why test a type

A runtime test proves that your code produces the right value. It cannot prove that your code has the right type, because by the time the test runs, the types are gone. Most of the time that is fine. The type checker already ran, and if the types were wrong, the build would have failed. But some types are small programs themselves, such as a generic that maps one shape to another, a conditional type that picks a branch or the inferred return type of a complex function. Those can drift without a sound. Someone widens a parameter, an `any` creeps in or an inference collapses to `unknown`, and nothing fails, because the type still compiles. It is just no longer the type you meant.

A *type test* pins that down. It is a check that runs at type-checking time and fails the build when a type stops matching what you asserted. It is the regression test for type-level work from modules like [[conditional-types]], [[mapped-types]] and [[type-level-programming]]. It is the place to write down that a generic, given this input, must produce exactly this type, so that a later edit that breaks it is a failing test and not a surprise in the editor of someone who uses your code.

Vitest has this built in, as an experimental mode. You do not run the assertions, because the compiler checks them.

## Turning it on

Type tests live in files named `*.test-d.ts`, with `-d` for the types, and they run under `vitest --typecheck`. That flag changes what Vitest does. Instead of running the files, it hands them to `tsc` and reports the type errors as test failures. It drives a real `tsc`, so it needs a `tsconfig.json` to know your compiler settings.

Write a module, a type test beside it and the config.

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

These commands print nothing. Now run the type checker over them.

```console
$ vitest run --typecheck

Testing types with tsc and vue-tsc is an experimental feature.
Breaking changes might not follow SemVer, please pin Vitest's version when using it.

 RUN  v4.1.12 /home/learner/lab/testing/types

 ✓  TS  user.test-d.ts (2 tests)
   ✓ makeUser has the right shape
   ✓ firstId can be undefined

 Test Files  1 passed (1)
      Tests  2 passed (2)
Type Errors  no errors
   Start at  15:44:41
   Duration  65ms (transform 0ms, setup 0ms, import 0ms, tests 0ms, environment 0ms, typecheck 56ms)
```

Four parts of this report are new. The two lines at the top are a banner, which says that the mode is experimental. The advice to pin your Vitest version is real, because the output and the matchers of type testing can change between minor releases, so a project that relies on them should fix the version. `TS` on the file line marks a type test, and the two test names under it have check marks, because neither of them produced a type error. The `Type Errors  no errors` line counts type errors across the collected files, and zero is a pass. `Duration` ends in `typecheck 56ms`, and almost all of the run is `tsc` compiling, because that is what this mode really does.

Forget the `tsconfig.json`, and Vitest cannot start the checker at all. The run stops with `Error: TypeScript compiler returned help text instead of type checking results.` and the hint `This usually means the tsconfig file was not found.` The summary still says `Type Errors  no errors`, because no check ran, and the line `Errors  1 error` under it is the one that marks the failure. A type test without a config is not a failing test. It is a test that never ran.

```quiz
id: ttt-what-runs
question: "Under `vitest run --typecheck`, what checks the assertions in a `*.test-d.ts` file?"
options:
  - text: "`tsc`, because Vitest hands the files to the TypeScript compiler and reports its type errors as failures"
    correct: true
  - "The test functions, because they run and throw when a type is wrong"
  - "A snapshot, because Vitest compares the types with a file that it stored earlier"
  - "ESLint, because its type-aware rules flag the mismatches"
explain: "Type-testing mode does not run the file. It runs a real `tsc` over the collected `*.test-d.ts` files, which is why it needs a `tsconfig.json`, and turns each type error into a failed test. The `test` wrapper only groups and names the assertions."
```

## expectTypeOf and its navigators

`expectTypeOf` is the type-level partner of `expect`. It takes a value or a type argument and gives you an object of *type matchers*, and the compiler checks every one of them. The matcher that you will use most is `toEqualTypeOf<T>()`, which holds only when the two types are exactly equal, in both directions.

You rarely assert on the whole value. You *navigate* to the part that you want to assert. `expectTypeOf(fn).returns` is the return type of the function, `.parameters` is its parameter list as a tuple, and `.toBeFunction()` checks that it can be called at all. For object types, there is `.toHaveProperty("key")`. To check that one type is assignable to another, a subtype of it, instead of exactly equal, there is `toExtend`.

```text
expectTypeOf<{ id: number; name: string }>().toExtend<{ id: number }>()
expectTypeOf<{ id: number }>().not.toEqualTypeOf<{ id: number; name: string }>()
```

The first holds, because the larger type extends the smaller one, which means that it is assignable to it. The second uses `.not`, which negates any matcher, to assert that the two are not equal, and they are not, because one has an extra property. `toEqualTypeOf` means exactly this type, and `toExtend` means at least this type. That is the same split as equality against assignability in [[assignability-and-variance]], and picking the wrong one is the most common way that a type test passes when it should fail.

```quiz
id: ttt-equal-vs-extend
question: "You want to assert that a function returns exactly `{ id: number }`, not a wider or narrower type. Which matcher do you use?"
options:
  - text: "`expectTypeOf(fn).returns.toEqualTypeOf<{ id: number }>()`, because it requires the two types to be equal both ways"
    correct: true
  - "`expectTypeOf(fn).returns.toExtend<{ id: number }>()`, because it checks the exact type"
  - "`expectTypeOf(fn).returns.toHaveProperty(\"id\")`, because a property check pins the whole shape"
  - "`expectTypeOf(fn).toBeFunction()`, because it checks the return type too"
explain: "`toEqualTypeOf` requires exact equality in both directions. `toExtend` only checks assignability, so a return type of `{ id: number; name: string }` would still pass it. `toHaveProperty` and `toBeFunction` are even looser, and they would miss most changes to the shape."
```

## Reading a failure

Make a claim that is wrong on purpose. Assert that `makeUser` returns a `string` when it returns a `User`.

```console
$ cat > wrong.test-d.ts <<'EOF'
import { expectTypeOf, test } from "vitest"
import { makeUser } from "./user.ts"

test("a wrong type claim", () => {
  expectTypeOf(makeUser).returns.toEqualTypeOf<string>()
})
EOF

$ vitest run --typecheck wrong.test-d.ts

Testing types with tsc and vue-tsc is an experimental feature.
Breaking changes might not follow SemVer, please pin Vitest's version when using it.

 RUN  v4.1.12 /home/learner/lab/testing/types

 ❯  TS  wrong.test-d.ts (1 test | 1 failed)
   × a wrong type claim

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  wrong.test-d.ts > a wrong type claim
TypeCheckError: Type 'string' does not satisfy the constraint '{ [x number] "Expected string, Actual never"; anchor? "Expected function, Actual never" | undefined; at? "Expected function, Actual never" | undefined; big? "Expected function, Actual never" | undefined; ... 50 more ...; [iterator]? "Expected function, Actual never" | undefined; }'.
 ❯ wrong.test-d.ts:5:48
      3|
      4| test("a wrong type claim", () => {
      5|   expectTypeOf(makeUser).returns.toEqualTypeOf<string>()
       |                                                ^
      6| })
      7|

⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯[1/1]⎯


 Test Files  1 failed (1)
      Tests  1 failed (1)
Type Errors  1 failed
   Start at  15:44:42
   Duration  72ms (transform 0ms, setup 0ms, import 0ms, tests 0ms, environment 0ms, typecheck 63ms)
```

`cat` prints nothing. The failure is a `TypeCheckError`, not an `AssertionError`, because it came from the compiler. The message looks odd. `expectTypeOf` works by turning a wrong assertion into a constraint violation, so the error reads `Type 'string' does not satisfy the constraint` and then prints a long object type whose property types spell out the mismatch, `"Expected string, Actual never"` first. The `... 50 more ...` inside it is the compiler shortening that type. You do not read that object closely. You read two things, the `×` line that names the failed test, and `wrong.test-d.ts:5:48` with the caret under the type argument of the failed assertion. `Type Errors  1 failed` in the summary confirms that a type test broke, not a runtime test.

## assertType, and tsd

`expectTypeOf` is the expressive tool. When all you want is to check that a value is assignable to a type, `assertType<T>(value)` is shorter. It is a compile error if `value` does not fit `T`, and nothing more.

```text
import { assertType } from "vitest"
const u = makeUser(1, "ada")
assertType<User>(u)        // fine
assertType<string>(u)      // Argument of type 'User' is not assignable to parameter of type 'string'.
```

Outside Vitest, the established tool for the same job is `tsd`. It checks `*.test-d.ts` files with its own copy of the compiler and helpers like `expectType` and `expectError`, and many published libraries use it to test the `.d.ts` files that they ship. It is not installed in this course, and you do not need both. If you already run Vitest, its `--typecheck` mode covers the same ground without a second tool. Reach for `tsd` when a package tests only its types and does not use Vitest otherwise.

## What type tests cannot do

Keep the boundary clear. A type test runs at compile time and sees only types. It cannot check the runtime behavior of a value, so it never replaces the ordinary tests from the rest of this module, and it sits beside them. It costs a full `tsc` pass on every run. And `toEqualTypeOf` is strict in ways that sometimes surprise. An intersection such as `{ id: number } & { name: string }` and the same object type written in one piece compare unequal, and so do two types that differ only by a `readonly` modifier. The error for such a mismatch reads `Expected 1 arguments, but got 0.`, which says nothing about types. When a comparison fails and you are sure that the types are the same, check for exactly those differences. For an intersection, compare with `expectTypeOf<A>().branded.toEqualTypeOf<B>()`, which looks through it.

## Mistakes

```mistakes
- **Running type tests without `--typecheck`.** Plain `vitest run` does not collect `*.test-d.ts` files at all. With no other tests in the folder, it prints `No test files found, exiting with code 1`, and next to other tests, it skips them without a word. Either way, no type is checked. The flag is what makes the compiler the judge.
- **No `tsconfig.json` in the project.** Type-testing mode drives a real `tsc` and needs its config. Without one, Vitest cannot start the checker and reports that it got help text instead of results. The summary still says `Type Errors  no errors`, so read the `Errors` line under it too.
- **Using `toExtend` where you meant `toEqualTypeOf`.** `toExtend` only checks assignability, so a wider type slips through. If you mean exactly this type, use `toEqualTypeOf`.
- **Not pinning the Vitest version.** The mode is experimental, and matcher names and output can change between minor releases. A project that relies on type tests should pin the version, as the banner says.
- **Treating a type test as a runtime test.** It checks types, never values. `makeUser` could return the wrong object, and a type test would still pass. You need both kinds of test.
```

## Practice

```task
id: ttt-pin-a-return-type
title: Pin the return type of a generic function
goal: |
  Work in `~/lab/testing/typecheck`. The setup writes a module `box.ts`, which exports `wrap<T>(value: T): { value: T }`, and a `tsconfig.json`. Write a type test `box.test-d.ts` that asserts with `expectTypeOf` that `wrap("hi")` has exactly the type `{ value: string }`, and that `wrap` is a function.

  The check runs `vitest run --typecheck`, looks for `Type Errors  no errors`, and must print exactly:

  ```
  ok
  ```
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
  - 'Run `vitest run --typecheck`, and look for the line `Type Errors  no errors`.'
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
  Work in `~/lab/testing/typecheck`. The setup writes `ids.ts`, which exports `ids(xs: { id: number }[]): number[]`, and a `tsconfig.json`. Write `ids.test-d.ts`, which asserts with `expectTypeOf` that `ids([{ id: 1 }])` is exactly `number[]`, and with `.not.toEqualTypeOf` that it is not `(number | undefined)[]`, which shows that no element is ever `undefined`.

  The check runs `vitest run --typecheck ids.test-d.ts`, looks for `Type Errors  no errors`, and must print exactly:

  ```
  ok
  ```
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
  - 'Negate a matcher with `.not`, as in `expectTypeOf(...).not.toEqualTypeOf<(number | undefined)[]>()`.'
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
