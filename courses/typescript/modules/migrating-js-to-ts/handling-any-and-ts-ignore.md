---
id: handling-any-and-ts-ignore
title: "Handling any and @ts-expect-error"
summary: "A migration always leaves a few errors that you cannot fix today, and how you put them off decides whether the debt stays visible or hides. `@ts-expect-error` is the honest suppression. It becomes an error itself as soon as the problem under it is fixed, so a stale one shows up instead of hiding, while `@ts-ignore` stays quiet forever. This lesson suppresses a real error with each directive and watches `@ts-expect-error` raise `TS2578` when there is nothing left to suppress, while `@ts-ignore` stays silent in the same spot. It then contrasts `any`, which turns checking off and spreads, with `unknown`, the safer type for data whose shape you do not know, which forces a check before use."
minutes: 25
objectives:
  - "Suppress the error on a single line with `@ts-expect-error` or `@ts-ignore`"
  - "See `@ts-expect-error` report `TS2578` once the error under it is gone"
  - "Explain why `@ts-expect-error` is preferred over the silent `@ts-ignore`"
  - "Recognize that `any` turns off checking and spreads through the code"
  - "Use `unknown` instead of `any` for external data, and narrow it before use"
sources:
  - title: "TypeScript 3.9 release notes: @ts-expect-error comments"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-9.html#-ts-expect-error-comments
  - title: "TypeScript Handbook: The any type"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TypeScript 3.0 release notes: the unknown type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-0.html#new-unknown-top-type
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The techniques, such as `typeof`, `in`, `instanceof` and truthiness checks, that turn an `unknown` into a known type that the compiler lets you use. They are the other half of choosing `unknown` over `any`."
  - title: "TSConfig Reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
    kind: reference
    note: "The flag that makes an implicit `any` an error. An explicit `any` that you write by hand is always allowed, and this lesson is about containing the explicit ones that you choose to keep."
---

## Two ways to suppress one line

Sometimes the honest state of a migration is that a line has a type error, you understand it, and you cannot fix it this hour. TypeScript gives you two comment directives that suppress the error on the next line, and the choice between them matters more than it looks.

`@ts-expect-error` says that you expect the next line to have an error and want it suppressed. Put it above a real error, and the error goes away:

```console runnable
$ mkdir -p ~/lab/migrating-js-to-ts/suppress

$ cd ~/lab/migrating-js-to-ts/suppress

$ cat > deferred.ts <<'EOF'
// @ts-expect-error migrating this module, revisit before release
const count: number = "twelve"

console.log(count)
EOF

$ tsc --noEmit deferred.ts

$ echo "exit $?"
exit 0
```

The exit status is 0, because the `TS2322` that `const count: number = "twelve"` would normally raise is suppressed. Note what suppression does and does not do. It silences the compiler, not the bug. The value is still the string `"twelve"`, so the program runs with wrong data:

```console runnable
$ tsx deferred.ts
twelve
```

A suppression is a promise to come back, never a fix, which is why the directive that you choose matters.

## Only @ts-expect-error reports itself when stale

Here is the difference. Fix the error by making the value a real `number`, but leave the `@ts-expect-error` comment in place. Now there is nothing to suppress, and the directive reports itself:

```console runnable
$ cat > fixed.ts <<'EOF'
// @ts-expect-error migrating this module, revisit before release
const count: number = 12

console.log(count)
EOF
```

```console
$ tsc --noEmit fixed.ts
fixed.ts(1,1): error TS2578: Unused '@ts-expect-error' directive.
```

`TS2578` at `(1,1)` points at the comment itself. Once the error that it covered is gone, the suppression becomes an error, which forces you to delete it. Your suppressions can never quietly outlive the problems that they mark, because the compiler makes you clean up.

Now try the same case with `@ts-ignore`. Fix the error, leave the directive, and the compiler says nothing:

```console runnable
$ cat > silent.ts <<'EOF'
// @ts-ignore migrating this module, revisit before release
const count: number = 12

console.log(count)
EOF

$ tsc --noEmit silent.ts

$ echo "exit $?"
exit 0
```

The exit status is 0. The `@ts-ignore` stays there suppressing nothing, forever. Worse, if someone later turns that line back into an error, the `@ts-ignore` hides it, and a stale directive silently covers a new bug. So prefer `@ts-expect-error`. It keeps every suppression honest by failing as soon as it is no longer needed. Use `@ts-ignore` only in the rare case where an error appears under one setting and not under another, such as code that is checked with two configs, and you do not want the directive itself to fail half the time.

```quiz
id: ha-expect-vs-ignore
question: "Why prefer `@ts-expect-error` over `@ts-ignore` for suppressing a migration error?"
options:
  - text: "It reports `TS2578` once the error is fixed, because a directive with nothing to suppress is an error, while `@ts-ignore` stays silent and can hide a new error"
    correct: true
  - "It fixes the error, because `@ts-expect-error` corrects the type while `@ts-ignore` only hides it"
  - "`@ts-ignore` no longer works, because it was removed from the compiler"
  - "It covers the whole file, because `@ts-expect-error` applies to every line below it"
explain: "Both suppress the error on the next line. The difference is what happens later. `@ts-expect-error` is an error when it has nothing to suppress, so it cannot go stale. `@ts-ignore` is silent whether or not there is an error, which lets an old directive hide a new bug."
```

## any switches checking off

The other tool that people overuse under a deadline is `any`. An explicit `any` is always allowed, because `noImplicitAny` only forbids the implicit kind. It is tempting because it makes every error on a value disappear. It does so by turning type-checking off for that value entirely. Any property, any call and any assignment is permitted and checked against nothing.

```console runnable
$ cat > escape.ts <<'EOF'
function viaAny(input: any): string {
  return input.whatever.deeply.nested
}

function viaUnknown(input: unknown): string {
  return input.whatever
}

console.log(viaAny({}))
EOF
```

```console
$ tsc --noEmit escape.ts
escape.ts(6,10): error TS18046: 'input' is of type 'unknown'.
```

Look at what did and did not cause an error. `viaAny` reaches three properties deep into `input.whatever.deeply.nested` with no complaint. `any` turned checking off, so a chain that will crash at runtime passes the check. `viaUnknown` cannot even read one property. `TS18046` at `(6,10)` stops `input.whatever` at `input`, because `unknown` permits nothing until you prove what the value is. That contrast is the whole argument.

The real danger of `any` is that it spreads. A property read or a call on an `any` value is also `any`, so it flows into the next variable and the next function, until a whole region of your typed codebase is silently unchecked. One `any` at a boundary can undo the types of everything that it touches.

## unknown is the safer choice

For a value whose type you do not know yet, such as a parsed payload, a value returned by a third-party library or data that crosses the migration boundary, `unknown` is the right default, not `any`. It accepts anything, so the untyped edge can hand you any value. But it lets you do nothing with the value until you narrow it to a known type with a real runtime check:

```console runnable
$ cat > safe.ts <<'EOF'
function len(x: unknown): number {
  if (typeof x === "string") {
    return x.length
  }
  return 0
}

console.log(len("hello"))
console.log(len(42))
EOF

$ tsc --strict --noEmit safe.ts

$ echo "exit $?"
exit 0

$ tsx safe.ts
5
0
```

Inside the `typeof x === "string"` guard, `x` is narrowed to `string`, so `x.length` is allowed. Outside it, the function returns `0`. That is why `len("hello")` prints `5` and `len(42)` prints `0`. The untyped value entered as `unknown`, was checked once at the edge and became a known type inside the guard, so the lack of types stayed in one place instead of spreading. When you must keep an `any`, and sometimes you must, isolate it behind a function that returns a real type. The `any` then lives on one line, and everything around it stays checked. [[narrowing]] covers the guards in full, and [[the-top-and-bottom]] contrasts `any`, `unknown` and `never` as types.

```mistakes
- **Using `@ts-ignore` by habit.** It never complains, so it outlives the bug that it covered and can hide a new one on the same line. Default to `@ts-expect-error`, which forces its own removal.
- **Leaving a bare `@ts-expect-error` with no comment.** Write why after it, such as a ticket number or a reason. A bare suppression tells the next reader nothing about the work that is still owed.
- **Using `any` to silence a tricky type.** `any` turns off checking and spreads through every value that it touches. For data of an unknown shape, use `unknown` and narrow it. For a known shape, write the type.
- **Treating `unknown` as a nuisance.** The errors that it raises are the point. It makes you check external data before you trust it, and that check is the safety that `any` throws away.
```

## Practice

```task
id: ha-expect-error
title: Suppress an error, then watch the directive report itself
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-suppress`. Write two files, each starting with a `// @ts-expect-error migrating, revisit` comment. In `defer.ts`, the next line is `const id: number = "abc"`, a real error that the directive suppresses, so the file reports no errors. In `done.ts`, the next line is a valid `const id: number = 7`, so the directive has nothing to suppress and reports `TS2578`. End each file with `console.log(id)`.

  One check runs `tsc --noEmit defer.ts`, which must report no errors. Another runs `tsc --noEmit done.ts` and looks for `TS2578` in its output.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-suppress
hints:
  - 'The directive suppresses the error on the line directly below it.'
  - 'When the value is a valid number, there is no error to suppress, so the directive itself is the error.'
  - 'The check pipes the output of `tsc` into `grep`, which looks for `TS2578`.'
checks:
  - name: The directive suppresses a real error
    run: cd /home/learner/lab/migrating-js-to-ts/practice-suppress && tsc --noEmit defer.ts && echo clean
    expect: clean
  - name: A pointless directive self-cleans with TS2578
    run: cd /home/learner/lab/migrating-js-to-ts/practice-suppress && tsc --noEmit done.ts 2>&1 | grep -q TS2578 && echo caught
    expect: caught
solution: |
  cd ~/lab/migrating-js-to-ts/practice-suppress
  cat > defer.ts <<'EOF'
  // @ts-expect-error migrating, revisit
  const id: number = "abc"

  console.log(id)
  EOF
  cat > done.ts <<'EOF'
  // @ts-expect-error migrating, revisit
  const id: number = 7

  console.log(id)
  EOF
  tsc --noEmit defer.ts
```

```task
id: ha-unknown-narrow
title: Replace any with unknown and narrow
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-suppress`. Write `measure.ts` with a function `size(x: unknown): number`. It returns `x.length` when `x` is a string, which you check with `typeof x === "string"`, the number itself when `x` is a number and `0` otherwise. End the file with `console.log(size("hey"))`, `console.log(size(10))` and `console.log(size(true))`.

  One check runs `tsc --strict --noEmit measure.ts`, which must report no errors. The output of `tsx measure.ts` must be exactly:

  ```
  3
  10
  0
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-suppress
hints:
  - 'Narrow with `if (typeof x === "string")` before reading `.length`.'
  - 'A second guard `typeof x === "number"` lets you return `x` directly.'
  - 'Run it with `tsx measure.ts`.'
checks:
  - name: The unknown version passes strict
    run: cd /home/learner/lab/migrating-js-to-ts/practice-suppress && tsc --strict --noEmit measure.ts && echo clean
    expect: clean
  - name: It runs with the narrowed results
    run: cd /home/learner/lab/migrating-js-to-ts/practice-suppress && tsx measure.ts
    expect: |
      3
      10
      0
solution: |
  cd ~/lab/migrating-js-to-ts/practice-suppress
  cat > measure.ts <<'EOF'
  function size(x: unknown): number {
    if (typeof x === "string") {
      return x.length
    }
    if (typeof x === "number") {
      return x
    }
    return 0
  }

  console.log(size("hey"))
  console.log(size(10))
  console.log(size(true))
  EOF
  tsc --strict --noEmit measure.ts
  tsx measure.ts
```
