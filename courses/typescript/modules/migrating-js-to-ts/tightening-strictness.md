---
id: tightening-strictness
title: "Tightening strictness"
summary: "`strict` is not one setting but a family of checks, and a migration earns the right to turn them on one at a time. Starting a port with full strictness buries you in errors; starting with `strict: false` and ratcheting individual flags up — fixing each class of error before enabling the next — turns an avalanche into a sequence of finite, reviewable steps. This lesson watches a null bug and an implicit-`any` bug slip past `strict: false`, then enables `strictNullChecks` and `noImplicitAny` one at a time to catch each, fixes a possibly-`undefined` access the proper way, and confirms the finished file passes the whole `strict` bundle."
minutes: 25
objectives:
  - "Explain that `strict` is a bundle of individual checks, not a single flag"
  - "Enable one strictness flag at a time to bound the errors you face"
  - "Catch an implicit-`any` with `noImplicitAny` and a null bug with `strictNullChecks`"
  - "Fix a possibly-`undefined` access with a guard rather than an assertion"
  - "Confirm a file passes the full `strict` bundle once the ratchet is complete"
sources:
  - title: "TypeScript tsconfig: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
  - title: "TypeScript tsconfig: strictNullChecks"
    url: https://www.typescriptlang.org/tsconfig/#strictNullChecks
  - title: "TypeScript tsconfig: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
resources:
  - title: "TypeScript Handbook: null and undefined"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#null-and-undefined
    kind: docs
    note: "How `strictNullChecks` changes the meaning of every type — `null` and `undefined` stop being assignable to everything and must be handled or narrowed away. The single highest-value flag in the strict family."
  - title: "TypeScript tsconfig: strictPropertyInitialization"
    url: https://www.typescriptlang.org/tsconfig/#strictPropertyInitialization
    kind: reference
    note: "A strict-family member specific to classes: every declared property must be assigned in the constructor or marked optional. Worth knowing by name so you recognize its errors when the ratchet reaches it."
---

## strict is a bundle, not a switch

`strict: true` is a convenience that turns on a whole family of individual checks at once. The important members include `noImplicitAny` (no untyped values sneaking through), `strictNullChecks` (`null` and `undefined` must be handled), `strictFunctionTypes`, `strictPropertyInitialization` (class fields must be initialized), `noImplicitThis`, and `useUnknownInCatchVariables`. Each has its own flag and can be set on its own.

That decomposition is the key to a migration. If you flip `strict: true` on a large JavaScript port, you get every class of error from every file in one overwhelming list. Instead you set `strict: false` as the baseline and enable the members one at a time — `noImplicitAny` this week, `strictNullChecks` next — fixing all the errors from one flag before turning on the next. Each flag is a finite, reviewable amount of work, and the project stays green between steps.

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

With `strict: false`, both bugs are invisible — `null` assigns to `string`, and untyped parameters are allowed:

```console runnable
$ tsc --strict false --noEmit nullable.ts untyped.ts

$ echo "exit $?"
exit 0
```

Exit 0. A `string` holding `null` and two `any` parameters, and the compiler said nothing. That is the baseline a migration starts from — permissive on purpose, so the project compiles while you still have work to do.

```quiz
id: ts-bundle
question: "What is `strict: true` in a `tsconfig`?"
options:
  - text: "A bundle that enables a family of individual checks — `noImplicitAny`, `strictNullChecks`, and others — each of which can also be set on its own"
    correct: true
  - "A single check that can only be on or off as a whole"
  - "An alias for `noImplicitAny` alone"
  - "A setting that only affects `.js` files"
explain: "`strict` switches on a group of related flags at once. Because each is independently settable, a migration can leave `strict: false` and ratchet the members up one at a time, bounding the errors to one class at a step."
```

## Enable one flag, catch one class of bug

Turn on just `strictNullChecks` — leaving `strict` off — and the null bug surfaces while the implicit-`any` stays quiet:

```console
$ tsc --strict false --strictNullChecks --noEmit nullable.ts
nullable.ts(2,9): error TS2322: Type 'null' is not assignable to type 'string'.
```

`TS2322`: with `strictNullChecks` on, `null` is no longer assignable to `string` — it has its own type now, and a `string` variable cannot hold it. This is the flag that catches the entire category of "cannot read property of null/undefined" runtime crashes at compile time, which is why it is the highest-value member of the bundle and usually the most work to adopt.

Now the other flag, in isolation. Turn on just `noImplicitAny` and the untyped parameters light up while the null bug stays quiet:

```console
$ tsc --strict false --noImplicitAny --noEmit untyped.ts
untyped.ts(1,19): error TS7006: Parameter 'price' implicitly has an 'any' type.
untyped.ts(1,26): error TS7006: Parameter 'percent' implicitly has an 'any' type.
```

`TS7006`, exactly the implicit-`any` error a rename surfaces — but here you chose when to face it by enabling one flag. This is the ratchet in action: each flag isolates one class of error, you fix that class across the codebase, commit, and move to the next. You are never staring at a mixed pile of every error at once.

```quiz
id: ts-ratchet
question: "Why enable strictness flags one at a time instead of setting `strict: true` at the start of a migration?"
options:
  - text: "Each flag surfaces one class of error; fixing them a class at a time keeps the work finite and the project green between steps"
    correct: true
  - "Individual flags catch bugs that `strict: true` misses"
  - "`strict: true` is slower to compile than individual flags"
  - "Individual flags apply to `.js` files while `strict` does not"
explain: "`strict: true` surfaces every class of error from every file at once — overwhelming on a real port. Enabling members one at a time bounds each step to a single error category you can fix and commit before taking on the next."
```

## Fix it properly, then raise the ratchet

Catching a possibly-`undefined` access is only half the job; the fix matters. `strictNullChecks` turns an optional property into `T | undefined`, so using it without handling the `undefined` is an error:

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

`TS18048` is `strictNullChecks` doing exactly its job: `timeout?` means `number | undefined`, and you cannot multiply `undefined`. The temptation under deadline is to silence it with a `!` assertion (`c.timeout! * 1000`), which just promises the compiler it is never undefined — a promise `ms({})` breaks. The honest fix handles the missing case, here with `??` to supply a default:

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

With the guard in place, the file passes the *entire* `strict` bundle — not just the one flag — and runs for both inputs:

```console runnable
$ tsc --strict --noEmit config.ts

$ echo "exit $?"
exit 0

$ tsx config.ts
5000
0
```

That is the shape of a finished migration step: enable a flag, read the errors, fix each one properly rather than asserting it away, and confirm the stricter compile is clean. Repeat until `strict: true` itself is green, at which point you delete the individual overrides and just keep `strict`. The judgement of when an assertion or an `any` *is* the right call — rarely, and deliberately — is the subject of the next lesson, on handling `any` and `@ts-expect-error`, and the overall sequence is this module's final lesson, a migration plan.

```mistakes
- **Starting a port with `strict: true`.** You get every error class from every file at once. Baseline at `strict: false` and raise one member flag at a time.
- **Silencing `strictNullChecks` with `!` instead of handling the case.** `c.timeout!` promises the value is present; the first caller who omits it gets the crash the flag was warning about. Use a guard, a default, or narrowing.
- **Leaving `strict: false` as the permanent state.** The loose baseline is a scaffold for the migration, not a destination. The goal is `strict: true` with the per-flag overrides deleted.
- **Assuming `strict` is a single check.** It is a bundle; a file can pass `noImplicitAny` and still fail `strictNullChecks`. Know the members so you can enable and debug them individually.
```

## Practice

```task
id: ts-ratchet-flag
title: Ratchet one flag at a time
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-strict`. Write `pick.ts` with an interface `Settings { label?: string }` and a function `shout(s: Settings): string` that returns `s.label.toUpperCase()`. Confirm it compiles under `tsc --strict false --noEmit pick.ts` but fails with `TS18048` under `tsc --strict false --strictNullChecks --noEmit pick.ts` — the ratchet catching the possibly-`undefined` access.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-strict
hints:
  - 'An optional property `label?` has type `string | undefined` once `strictNullChecks` is on.'
  - 'With `strict false` and no null checks, the `undefined` is invisible.'
  - 'Redirect stderr with `2>&1` before the grep.'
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
  Still in `~/lab/migrating-js-to-ts/practice-strict`, write `greeting.ts` with `interface Settings { label?: string }` and a function `shout(s: Settings): string` that returns the label uppercased, defaulting to `"hi"` when it is missing — use `(s.label ?? "hi").toUpperCase()`. It must pass the full `tsc --strict --noEmit greeting.ts` and run for both a present and an absent label.

  With calls `console.log(shout({ label: "go" }))` then `console.log(shout({}))`, the output must be:

  ```
  GO
  HI
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-strict
hints:
  - 'Supply a default with `??` before calling the string method.'
  - 'A guarded value passes `strict` with no assertion needed.'
  - 'Run with `tsx greeting.ts`.'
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
