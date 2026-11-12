---
id: type-assertions
title: Type assertions
summary: "A type assertion tells the compiler to treat a value as a type you claim it has, with `value as Type`. It is a promise, not a check: no code runs, nothing is converted, and if your claim is wrong the compiler believes you anyway and the bug surfaces at runtime. This lesson covers the `as` form and the older angle-bracket form, the special `as const` that freezes a value into literal types, the `as unknown as` escape hatch for forcing a conversion the compiler refuses, and — most importantly — why an assertion is the thing to reach for last, after narrowing and validation have failed you."
minutes: 25
objectives:
  - "Assert a type with `as`, and recognize the angle-bracket form"
  - "Explain that an assertion is a compile-time promise, not a runtime conversion"
  - "Freeze a value into literal types with `as const`"
  - "Force a rejected conversion with the `as unknown as` double assertion"
  - "Prefer narrowing and validation, and reach for an assertion only as a last resort"
sources:
  - title: "TypeScript Handbook: Type Assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
  - title: "TypeScript Handbook: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "TypeScript Handbook: The Basics"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html
    kind: docs
    note: "The chapter that frames type-checking as finding mistakes before runtime — the backdrop for why an assertion, which silences that checking, is a tool of last resort."
  - title: "TypeScript 3.4 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html
    kind: reference
    note: "Where `as const` was introduced, with the exact rules: literal types are not widened, object and array literals become `readonly`. The reference for the second half of this lesson."
---

## What an assertion is

A type assertion overrides the type the compiler worked out, substituting one you name. You write it with `as`:

```text
const value: unknown = "hello"
const text = value as string
```

The crucial thing to understand is what this does **not** do. It does not check anything, it does not convert anything, and it emits no runtime code — the `as string` vanishes entirely when the types are erased. It is a *promise* to the compiler: "trust me, this is a `string`." The compiler takes your word and types `text` as `string` from then on. If you are right, fine. If you are wrong, nothing stops you — the error moves to runtime, which is exactly the thing TypeScript otherwise prevents.

See it fail. The assertion below compiles cleanly, then crashes when the code runs:

```console runnable
$ mkdir -p ~/lab/variables-and-operators/assertions

$ cd ~/lab/variables-and-operators/assertions

$ cat > lie.ts <<'EOF'
const value: unknown = "hello"
const n = value as number
console.log(n.toFixed(2))
EOF

$ tsc --noEmit lie.ts

$ echo "exit $?"
exit 0
```

`tsc` is silent and exits 0 — the compiler believed the assertion that `"hello"` is a `number`. Now run it:

```console runnable
$ node lie.ts
```
```text
TypeError: n.toFixed is not a function
```

The value was a string all along; `toFixed` is a number method, so it does not exist, and the program throws. The assertion did not make `"hello"` a number — it only stopped the compiler from warning you. This is why an assertion is a promise you are responsible for keeping.

```quiz
id: ta-promise
question: "What does `value as number` do at runtime?"
options:
  - text: "Nothing — it is erased; it only changes the type the compiler sees at compile time"
    correct: true
  - "Converts the value to a number, like `Number(value)`"
  - "Checks that the value is a number and throws if not"
  - "Rounds the value to an integer"
explain: "An assertion emits no runtime code. It is a compile-time promise that changes how the compiler types the value, with no conversion and no check. If the value is not really that type, the mistake surfaces later at runtime."
```

## The guard rail, and the angle-bracket form

TypeScript does place one limit on assertions: it rejects a direct assertion between two types that have no overlap, on the assumption it is a mistake:

```console runnable
$ cat > direct.ts <<'EOF'
const wrong = "hello" as number
EOF

$ tsc --noEmit direct.ts
direct.ts(1,15): error TS2352: Conversion of type 'string' to type 'number' may be a mistake because neither type sufficiently overlaps with the other. If this was intentional, convert the expression to 'unknown' first.
```

`TS2352` catches `"hello" as number` directly — a string and a number are unrelated, so the compiler suspects an error. (In the previous example the value was typed `unknown`, which overlaps everything, so that assertion was allowed.) The message names the escape hatch, which the next section covers.

There is also an older syntax for the same thing, the **angle-bracket** form: `<number>value` means the same as `value as number`. You will see it in older code, but prefer `as` — the angle-bracket form collides with JSX syntax and is forbidden in `.tsx` files, so `as` is the one that works everywhere.

## as const: freezing into literal types

One assertion is special and genuinely safe: `as const`. It tells the compiler to infer the **narrowest** possible type for a literal — keeping literal types instead of widening them, and making object and array literals deeply `readonly`:

```console runnable
$ cat > frozen.ts <<'EOF'
const point = { x: 1, y: 2 } as const
EOF

$ tsc --declaration --emitDeclarationOnly frozen.ts

$ cat frozen.d.ts
declare const point: {
    readonly x: 1;
    readonly y: 2;
};
```

Without `as const`, `point` would be `{ x: number; y: number }`. With it, each property is `readonly` and typed as its exact literal — `x` is `1`, not `number`. This is the tool for turning a literal into a fixed, precise value: a lookup table, a tuple of allowed strings, a configuration object you never mutate. Unlike the assertions above, `as const` cannot lie — it only ever makes the type *more* specific, so there is no runtime promise to break. The module [[type-guards-and-assertions]] goes deeper into `as const` and where it shines.

## as unknown as: the double assertion

When you genuinely must force a conversion the compiler rejects with `TS2352`, the message told you how: go through `unknown` first. Since `unknown` overlaps every type, `value as unknown as Target` is two legal assertions chained — out to the top type, then down to your target:

```console runnable
$ cat > double.ts <<'EOF'
const el = "42" as unknown as number
console.log(el)
EOF

$ node double.ts
42
```

This compiles and prints `42` — but notice the value is still the string `"42"`; the assertion changed only the type, so `el` is typed `number` while holding a string. `as unknown as` is a loud signal that you are overriding the type system completely, and it should be rare. Each time you write it, you take full responsibility for a claim the compiler explicitly refused to make.

## Assertion is not validation

Step back to the rule that matters. An assertion is a compile-time claim; it never inspects the value. When a value's real type is uncertain — data from `JSON.parse`, a network response, user input — an assertion is the *wrong* tool, because a wrong claim becomes a runtime crash. What you want there is to **narrow** the value with a real runtime check (the subject of [[narrowing]]), or to **validate** it against a schema (the subject of [[runtime-validation]]). Both of those actually look at the value. Reach for an assertion only when you know something the compiler cannot, and the value truly is what you say — a last resort, after checking has failed you, never a first move to quiet an error.

```mistakes
- **Using an assertion to silence an error you do not understand.** `x as Whatever` makes the red squiggle disappear and ships the bug. Find out why the types disagree; usually the fix is a real one.
- **Asserting data of unknown origin.** `JSON.parse(s) as User` promises a shape you never checked. Validate it instead — an assertion here is a crash waiting for bad input.
- **Confusing an assertion with a conversion.** `x as number` does not parse or round anything. Use `Number(x)` to actually convert.
- **Writing `as unknown as` casually.** It overrides the type system entirely. If you need it often, the types are modelled wrong somewhere.
```

## Practice

```task
id: ta-as-const
title: Freeze a lookup into literal types
goal: |
  Work in `~/lab/variables-and-operators/assertions`. Write `status.ts` with a `const STATUS = { ok: 200, notFound: 404 } as const`, then emit a declaration file and confirm the compiler froze the values into `readonly` literal types — `ok` typed as `200`, not `number`.

  Also print `STATUS.ok` so the file runs:

  ```
  200
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/assertions
hints:
  - 'Add `as const` to the object literal.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly status.ts` and read `status.d.ts`.'
  - 'The declaration should show `readonly ok: 200`.'
checks:
  - name: The value runs
    run: cd /home/learner/lab/variables-and-operators/assertions && node status.ts
    expect: '200'
  - name: The declaration shows a readonly literal type, not number
    run: cd /home/learner/lab/variables-and-operators/assertions && tsc --declaration --emitDeclarationOnly status.ts && grep -Eq 'readonly ok.*200' status.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/assertions
  cat > status.ts <<'EOF'
  const STATUS = { ok: 200, notFound: 404 } as const
  console.log(STATUS.ok)
  EOF
  node status.ts
  tsc --declaration --emitDeclarationOnly status.ts
  cat status.d.ts
```

```task
id: ta-watch-it-lie
title: Watch an assertion lie
goal: |
  Still in `~/lab/variables-and-operators/assertions`, write `claim.ts` that takes an `unknown` value holding the string `"hi"`, asserts it to a `number` with `as number`, and calls a number method on it (`.toFixed(1)`). Confirm it *compiles* cleanly with `tsc --noEmit claim.ts` — then observe it would crash at runtime.

  Run `tsc --noEmit claim.ts` and confirm it is silent (prints nothing, exits 0) — proof the assertion was accepted even though the value is a string. Capture that exit status.
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/assertions
hints:
  - 'Start from `const v: unknown = "hi"`, then `const n = v as number`.'
  - 'A clean `tsc --noEmit` prints nothing; capture `echo "exit $?"`.'
  - 'The point is that the compiler accepts the false claim.'
checks:
  - name: The false assertion compiles cleanly
    run: cd /home/learner/lab/variables-and-operators/assertions && tsc --noEmit claim.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/variables-and-operators/assertions
  cat > claim.ts <<'EOF'
  const v: unknown = "hi"
  const n = v as number
  console.log(n.toFixed(1))
  EOF
  tsc --noEmit claim.ts && echo clean
```
