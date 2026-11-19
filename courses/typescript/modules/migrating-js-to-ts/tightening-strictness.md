---
id: tightening-strictness
title: "Tightening strictness"
summary: "`strict` is not one setting but a family of checks, and a migration can turn them on one at a time. Starting a port with full strictness buries you in errors. Starting with `strict: false` and turning on single flags, fixing each class of error before you enable the next, turns that flood into a series of small steps that you can review. This lesson watches a null bug and an implicit `any` bug get past `strict: false`. It then enables `strictNullChecks` and `noImplicitAny` one at a time to catch each, fixes a possibly `undefined` access the proper way and confirms that the finished file passes the whole `strict` bundle."
minutes: 25
objectives:
  - "Explain that `strict` is a bundle of individual checks, not a single flag"
  - "Enable one strictness flag at a time to bound the errors you face"
  - "Catch an implicit `any` with `noImplicitAny` and a null bug with `strictNullChecks`"
  - "Fix a possibly `undefined` access with a guard instead of an assertion"
  - "Confirm that a file passes the full `strict` bundle once every flag is on"
sources:
  - title: "TSConfig Reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
  - title: "TSConfig Reference: strictNullChecks"
    url: https://www.typescriptlang.org/tsconfig/#strictNullChecks
  - title: "TSConfig Reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
resources:
  - title: "TypeScript Handbook: null and undefined"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#null-and-undefined
    kind: docs
    note: "How `strictNullChecks` changes the meaning of every type. `null` and `undefined` are no longer assignable to everything and must be handled or narrowed away. It is the most valuable flag in the strict family."
  - title: "TSConfig Reference: strictPropertyInitialization"
    url: https://www.typescriptlang.org/tsconfig/#strictPropertyInitialization
    kind: reference
    note: "A member of the strict family for classes. Every declared property must be assigned in the constructor or marked optional. Know it by name, so that you recognize its errors when your migration turns it on."
---

## strict is a bundle, not a switch

`strict: true` is a shortcut that turns on a whole family of single checks at once. The important members are these:

- `noImplicitAny`, so that no untyped values get through
- `strictNullChecks`, so that `null` and `undefined` must be handled
- `strictFunctionTypes`, which checks function parameters more strictly
- `strictPropertyInitialization`, so that class fields must be initialized
- `noImplicitThis` and `useUnknownInCatchVariables`

Each has its own flag and can be set on its own. Since TypeScript 6, `strict` is on by default, so the commands in this lesson pass `--strict false` to turn the bundle off.

Being able to split the bundle is the key to a migration. If you turn on `strict: true` for a large JavaScript port, you get every class of error from every file in one huge list. Instead, you set `strict: false` as the starting point and enable the members one at a time, such as `noImplicitAny` this week and `strictNullChecks` next week. You fix all the errors from one flag before you turn on the next. Each flag is a limited amount of work that you can review, and the project builds without errors between steps.

Set up two files, each with a bug that only a specific flag catches:

```console runnable
$ mkdir -p ~/lab/migrating-js-to-ts/strict

$ cd ~/lab/migrating-js-to-ts/strict

$ cat > nullable.ts <<'EOF'
function latest(): string {
  const value: string = null
  return value
}

console.log(latest())
EOF

$ cat > untyped.ts <<'EOF'
function discount(price, percent) {
  return price - price * (percent / 100)
}

console.log(discount(50, 10))
EOF
```

With `strict: false`, both bugs are invisible. `null` can be assigned to `string`, and untyped parameters are allowed:

```console runnable
$ tsc --strict false --noEmit nullable.ts untyped.ts

$ echo "exit $?"
exit 0
```

The exit status is 0. A `string` holds `null`, two parameters are `any`, and the compiler said nothing. That is where a migration starts. It is loose on purpose, so that the project compiles while you still have work to do.

```quiz
id: ts-bundle
question: "What is `strict: true` in a `tsconfig`?"
options:
  - text: "A bundle of checks such as `noImplicitAny` and `strictNullChecks`, because it turns on a family of flags that can each be set on their own"
    correct: true
  - "A single check, because it can only be on or off as a whole"
  - "An alias for `noImplicitAny`, because implicit `any` is the only strict error"
  - "A setting for `.js` files, because `.ts` files are always strict"
explain: "`strict` turns on a group of related flags at once. Because each one can be set on its own, a migration can leave `strict: false` and turn the members on one at a time, which limits each step to one class of error."
```

## Enable one flag, catch one class of bug

Turn on only `strictNullChecks` and leave `strict` off. The null bug shows up, while the implicit `any` stays quiet:

```console
$ tsc --strict false --strictNullChecks --noEmit nullable.ts
nullable.ts(2,9): error TS2322: Type 'null' is not assignable to type 'string'.
```

`TS2322` points at `(2,9)`, the variable `value`. With `strictNullChecks` on, `null` is no longer assignable to `string`. It has its own type now, and a `string` variable cannot hold it. This flag catches most of the runtime crashes that read a property of `null` or `undefined`, at compile time. That is why it is the most valuable member of the bundle, and usually the most work to adopt.

Now try the other flag on its own. Turn on only `noImplicitAny`, and the untyped parameters show errors while the null bug stays quiet:

```console
$ tsc --strict false --noImplicitAny --noEmit untyped.ts
untyped.ts(1,19): error TS7006: Parameter 'price' implicitly has an 'any' type.
untyped.ts(1,26): error TS7006: Parameter 'percent' implicitly has an 'any' type.
```

This is `TS7006`, the same implicit `any` error that a rename reveals, at `(1,19)` for `price` and `(1,26)` for `percent`. Here you chose when to face it by enabling one flag. Each flag isolates one class of error. You fix that class across the codebase, commit and move to the next, so you never face a mixed pile of every error at once.

```quiz
id: ts-ratchet
question: "Why enable strictness flags one at a time instead of setting `strict: true` at the start of a migration?"
options:
  - text: "To fix one class of error at a time, because each flag reports one class and the project builds between steps"
    correct: true
  - "To catch more bugs, because single flags find errors that `strict: true` misses"
  - "To compile faster, because `strict: true` is slower than single flags"
  - "To check `.js` files, because single flags apply to JavaScript and `strict` does not"
explain: "`strict: true` reports every class of error from every file at once, which is overwhelming on a real port. Enabling the members one at a time limits each step to a single class of error that you can fix and commit before you take on the next."
```

## Fix it properly, then tighten further

Catching a possibly `undefined` access is only half the job, because the fix matters too. `strictNullChecks` turns an optional property into `T | undefined`, so using it without handling the `undefined` is an error:

```console runnable
$ cat > config.ts <<'EOF'
interface Config {
  timeout?: number
}

function ms(c: Config): number {
  return c.timeout * 1000
}

console.log(ms({ timeout: 5 }))
EOF
```

```console
$ tsc --strict false --strictNullChecks --noEmit config.ts
config.ts(6,10): error TS18048: 'c.timeout' is possibly 'undefined'.
```

`TS18048` at `(6,10)`, the start of `c.timeout`, is `strictNullChecks` doing its job. `timeout?` means `number | undefined`, and you cannot multiply `undefined`. Under a deadline, it is tempting to silence the error with a `!` assertion, as in `c.timeout! * 1000`. That only promises the compiler that the value is never `undefined`, and `ms({})` breaks the promise by returning `NaN`. The honest fix handles the missing case, here with `??` to supply a default:

```console runnable
$ cat > config.ts <<'EOF'
interface Config {
  timeout?: number
}

function ms(c: Config): number {
  return (c.timeout ?? 0) * 1000
}

console.log(ms({ timeout: 5 }))
console.log(ms({}))
EOF
```

With the guard in place, the file passes the entire `strict` bundle, not only the one flag, and runs for both inputs:

```console runnable
$ tsc --strict --noEmit config.ts

$ echo "exit $?"
exit 0

$ tsx config.ts
5000
0
```

`tsc` reports no errors, and `tsx` prints `5000` for `{ timeout: 5 }` and `0` for `{}`. That is the shape of a finished migration step. You enable a flag, read the errors, fix each one properly instead of asserting it away and confirm that the stricter compile reports no errors. Repeat until `strict: true` itself passes. At that point, you delete the single flags and keep only `strict`. The next lesson covers when an assertion or an `any` is the right call, which is rarely and on purpose. The last lesson of this module puts the whole sequence together into a migration plan.

```mistakes
- **Starting a port with `strict: true`.** You get every class of error from every file at once. Start at `strict: false` and turn on one member flag at a time.
- **Silencing `strictNullChecks` with `!` instead of handling the case.** `c.timeout!` promises that the value is present. The first caller who leaves it out gets the bug that the flag warned about, `NaN` in this example, or a crash when the code calls a method on the value. Use a guard, a default or narrowing.
- **Leaving `strict: false` as the permanent state.** The loose setting is a scaffold for the migration, not a destination. The goal is `strict: true` with the single flags deleted.
- **Assuming that `strict` is a single check.** It is a bundle, and a file can pass `noImplicitAny` and still fail `strictNullChecks`. Know the members, so that you can enable and debug them one by one.
```

## Practice

```task
id: ts-ratchet-flag
title: Turn on one flag at a time
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-strict`. Write `pick.ts` with an interface `Settings { label?: string }` and a function `shout(s: Settings): string` that returns `s.label.toUpperCase()`. Confirm that it compiles under `tsc --strict false --noEmit pick.ts` but fails with `TS18048` under `tsc --strict false --strictNullChecks --noEmit pick.ts`, because the one flag catches the possibly `undefined` access.

  One check runs `tsc --strict false --noEmit pick.ts`, which must report no errors. Another runs `tsc --strict false --strictNullChecks --noEmit pick.ts` and looks for `TS18048` in its output.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-strict
hints:
  - 'An optional property `label?` has type `string | undefined` once `strictNullChecks` is on.'
  - 'With `strict false` and no null checks, the `undefined` is invisible.'
  - 'The check pipes the output of `tsc` into `grep`, which looks for `TS18048`.'
checks:
  - name: It compiles with strict off
    run: cd /home/learner/lab/migrating-js-to-ts/practice-strict && tsc --strict false --noEmit pick.ts && echo clean
    expect: clean
  - name: strictNullChecks catches the possibly-undefined access
    run: cd /home/learner/lab/migrating-js-to-ts/practice-strict && tsc --strict false --strictNullChecks --noEmit pick.ts 2>&1 | grep -q TS18048 && echo caught
    expect: caught
solution: |
  cd ~/lab/migrating-js-to-ts/practice-strict
  cat > pick.ts <<'EOF'
  interface Settings {
    label?: string
  }

  function shout(s: Settings): string {
    return s.label.toUpperCase()
  }

  console.log(shout({ label: "hi" }))
  EOF
  tsc --strict false --noEmit pick.ts
  tsc --strict false --strictNullChecks --noEmit pick.ts
```

```task
id: ts-fix-to-strict
title: Fix it up to full strict
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-strict`. Write `greeting.ts` with `interface Settings { label?: string }` and a function `shout(s: Settings): string` that returns the label in uppercase, with `"hi"` as the default when it is missing. Use `(s.label ?? "hi").toUpperCase()`. End the file with `console.log(shout({ label: "go" }))` and then `console.log(shout({}))`.

  One check runs `tsc --strict --noEmit greeting.ts`, which must report no errors. The output of `tsx greeting.ts` must be exactly:

  ```
  GO
  HI
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-strict
hints:
  - 'Supply a default with `??` before calling the string method.'
  - 'A guarded value passes `strict` with no assertion.'
  - 'Run it with `tsx greeting.ts`.'
checks:
  - name: It passes full strict
    run: cd /home/learner/lab/migrating-js-to-ts/practice-strict && tsc --strict --noEmit greeting.ts && echo clean
    expect: clean
  - name: It runs for both inputs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-strict && tsx greeting.ts
    expect: |
      GO
      HI
solution: |
  cd ~/lab/migrating-js-to-ts/practice-strict
  cat > greeting.ts <<'EOF'
  interface Settings {
    label?: string
  }

  function shout(s: Settings): string {
    return (s.label ?? "hi").toUpperCase()
  }

  console.log(shout({ label: "go" }))
  console.log(shout({}))
  EOF
  tsc --strict --noEmit greeting.ts
  tsx greeting.ts
```
