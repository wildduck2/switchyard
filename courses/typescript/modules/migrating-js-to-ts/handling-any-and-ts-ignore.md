---
id: handling-any-and-ts-ignore
title: "Handling any and @ts-expect-error"
summary: "A migration always leaves a few errors you cannot fix today, and how you defer them decides whether the debt stays visible or rots in silence. `@ts-expect-error` is the honest suppression: it errors itself the moment the underlying problem is fixed, so a stale one surfaces instead of hiding, while `@ts-ignore` goes quiet forever. This lesson suppresses a real error with each directive, watches `@ts-expect-error` raise `TS2578` when there is nothing left to suppress and `@ts-ignore` stay silent in the same spot, and then contrasts `any` — which switches checking off and spreads — with `unknown`, the safer landing place for genuinely-unknown data that forces a check before use."
minutes: 25
objectives:
  - "Suppress a single line's error with `@ts-expect-error` or `@ts-ignore`"
  - "See `@ts-expect-error` self-clean with `TS2578` once the error is gone"
  - "Explain why `@ts-expect-error` is preferred over the silent `@ts-ignore`"
  - "Recognize that `any` disables checking and propagates through the code"
  - "Reach for `unknown` over `any` for external data, narrowing before use"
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
    note: "The techniques — `typeof`, `in`, `instanceof`, truthiness — that turn an `unknown` into a known type the compiler will let you use. The other half of choosing `unknown` over `any`."
  - title: "TypeScript tsconfig: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
    kind: reference
    note: "The flag that makes an *implicit* `any` an error. An explicit `any` you write by hand is always allowed; this lesson is about containing the explicit ones you choose to keep."
---

## Two ways to suppress one line

Sometimes the honest state of a migration is: this line has a type error, I understand it, and I cannot fix it this hour. TypeScript gives you two comment directives that suppress the error on the **next line** — and the choice between them is more consequential than it looks.

`@ts-expect-error` says "I expect the next line to have an error, suppress it." Put it over a real error and the error goes away:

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

Exit 0 — the `TS2322` that `const count: number = "twelve"` would normally raise is suppressed. Note what suppression does and does not do: it silences the *compiler*, not the *bug*. The value is still the string `"twelve"`, so the program runs with wrong data:

```console runnable
$ tsx deferred.ts
twelve
```

A suppression is a promise to come back, never a fix. Which is exactly why the directive you choose matters.

## @ts-expect-error self-cleans; @ts-ignore does not

Here is the difference. Fix the underlying error — make the value a real `number` — but leave the `@ts-expect-error` comment in place. Now there is nothing to suppress, and the directive complains about *itself*:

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

`TS2578` is the self-cleaning property: once the error it was covering is gone, the suppression becomes an error, forcing you to delete it. Your suppressions can never silently outlive the problems they mark — the compiler makes you clean up.

Now the same scenario with `@ts-ignore`. Fix the error, leave the directive — and the compiler says nothing:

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

Exit 0. The `@ts-ignore` sits there suppressing nothing, forever. Worse, if someone later changes that line *back* into an error, the `@ts-ignore` hides it — a stale directive silently covering a brand-new bug. That is why the rule is simple: prefer `@ts-expect-error`. It keeps every suppression honest by failing the moment it is no longer needed. Reach for `@ts-ignore` only in the rare case where an error legitimately comes and goes (some generated code), and you do not want the directive itself to flap.

```quiz
id: ha-expect-vs-ignore
question: "Why prefer `@ts-expect-error` over `@ts-ignore` for suppressing a migration error?"
options:
  - text: "`@ts-expect-error` becomes `TS2578` once the underlying error is fixed, forcing you to remove it; `@ts-ignore` stays silent and can hide a newly introduced error"
    correct: true
  - "`@ts-expect-error` fixes the error while `@ts-ignore` only hides it"
  - "`@ts-ignore` is deprecated and no longer works"
  - "`@ts-expect-error` suppresses the whole file, which is cleaner"
explain: "Both suppress the next line's error. The difference is lifecycle: `@ts-expect-error` errors when it has nothing to suppress, so it cannot go stale, while `@ts-ignore` is silent whether or not there is an error — letting an old directive mask a new bug."
```

## any switches checking off

The other tool you over-reach for under deadline is `any`. An explicit `any` is always allowed — `noImplicitAny` only forbids the *implicit* kind — and it is tempting because it makes every error on a value disappear. It does so by switching type-checking *off* for that value entirely: any property, any call, any assignment is permitted, checked against nothing.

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

Look at what did and did not error. `viaAny` reaches three properties deep into `input.whatever.deeply.nested` with no complaint — `any` turned checking off, so a chain that will crash at runtime type-checks fine. `viaUnknown` cannot even read one property: `TS18046` stops `input.whatever` cold because `unknown` permits nothing until you prove what the value is. That contrast is the whole argument.

The real danger of `any` is that it *spreads*: the return of an `any` expression is `any`, so it flows into the next variable, the next function, infecting everything downstream until a whole region of your typed codebase is silently unchecked. One `any` at a boundary can undo the types of everything it touches.

## unknown is the safer landing place

For a value whose type you genuinely do not know yet — a parsed payload, a third-party return, data crossing the migration boundary — `unknown` is the right default, not `any`. It accepts anything (so the untyped edge can hand you any value) but lets you do nothing with it until you narrow it to a known type with a real runtime check:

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

Inside the `typeof x === "string"` guard, `x` is narrowed to `string`, so `x.length` is allowed; outside it, the function falls back. The untyped value entered as `unknown`, got checked once at the edge, and became a known type for the rest of the function — the untyped-ness contained to a single guard instead of spreading. When you must keep an `any` — and occasionally you must — isolate it behind a function that returns a real type, so the `any` lives on one line and everything around it stays checked. The [[narrowing]] module covers the guards in full, and [[the-top-and-bottom]] contrasts `any`, `unknown`, and `never` as types.

```mistakes
- **Using `@ts-ignore` by habit.** It never complains, so it outlives the bug it covered and can mask a new one on the same line. Default to `@ts-expect-error`, which forces its own removal.
- **Leaving a bare `@ts-expect-error` with no comment.** Write *why* after it — a ticket, a reason. A naked suppression tells the next reader nothing about what is owed.
- **Reaching for `any` to silence a tricky type.** `any` switches off checking and spreads through every value it touches. For unknown-shaped data use `unknown` and narrow; for a known shape, write the type.
- **Treating `unknown` as a nuisance.** The errors it raises are the point — it makes you check external data before trusting it. That check is the safety `any` throws away.
```

## Practice

```task
id: ha-expect-error
title: Suppress, then watch it self-clean
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-suppress`. Write two files, each starting with a `// @ts-expect-error migrating, revisit` comment. In `defer.ts` the next line is `const id: number = "abc"` — a real error the directive suppresses, so the file compiles clean. In `done.ts` the next line is a valid `const id: number = 7`, so the directive has nothing to suppress and reports `TS2578`. Confirm `defer.ts` is clean and `done.ts` self-cleans with `TS2578`.
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-suppress
hints:
  - 'The directive suppresses the error on the line directly below it.'
  - 'When the value is a valid number, there is no error to suppress, so the directive itself errors.'
  - 'Redirect stderr with `2>&1` before the grep.'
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
  Still in `~/lab/migrating-js-to-ts/practice-suppress`, write `measure.ts` with a function `size(x: unknown): number` that returns `x.length` when `x` is a string (guard with `typeof x === "string"`), the number itself when `x` is a number, and `0` otherwise. It must pass `tsc --strict --noEmit measure.ts` and run.

  With calls `console.log(size("hey"))`, `console.log(size(10))`, and `console.log(size(true))`, the output must be:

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
  - 'Run with `tsx measure.ts`.'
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
