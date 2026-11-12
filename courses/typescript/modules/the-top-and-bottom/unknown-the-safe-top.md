---
id: unknown-the-safe-top
title: "unknown, the safe top"
summary: "`unknown` is the type-safe counterpart of `any`: every value is assignable to it, so it accepts anything, but the compiler lets you do nothing with an `unknown` until you narrow it to a known type first. This lesson shows `unknown` swallowing values of every type, refusing a property access with `TS18046`, refusing assignment to a concrete type with `TS2322`, and then handing back full checking the moment you narrow with `typeof` — which is why `unknown`, not `any`, is the right type for a value that could be anything."
minutes: 24
objectives:
  - "Assign values of any type to `unknown`"
  - "Explain that `unknown` is the top type: every value is assignable to it"
  - "See `TS18046` when you operate on an `unknown` without narrowing"
  - "See `TS2322` when you assign an `unknown` to a concrete type"
  - "Narrow an `unknown` with `typeof` and regain full checking"
sources:
  - title: "TypeScript Handbook: unknown"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#unknown
  - title: "TypeScript 3.0 release notes: unknown"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-0.html#new-unknown-top-type
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Where `unknown` sits among the everyday types, alongside `any` — the chapter that frames the safe-top-versus-escape-hatch contrast."
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The narrowing techniques — `typeof`, `instanceof`, `in`, type guards — you use to turn an `unknown` into a usable type."
---

## A top type that stays safe

A **top type** is one that every value belongs to — the widest type there is. TypeScript has two: `any`, which you just met, and `unknown`. They accept the same values; the difference is everything that happens next. `any` turns checking *off*, so you can do anything with it and ship the bugs. `unknown` keeps checking *on*: it accepts any value, but the compiler then refuses every operation on it until you prove what it is. It is the top type with the safety left in.

Start with what the two share — `unknown` swallows a value of any type at all:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/unknown

$ cd ~/lab/the-top-and-bottom/unknown

$ cat > accept.ts <<'EOF'
const a: unknown = 42
const b: unknown = "duck"
const c: unknown = true
const d: unknown = [1, 2, 3]
const e: unknown = { kind: "cat" }
console.log("all assigned")
EOF

$ node accept.ts
all assigned
```

Every assignment is legal, just as it would be for `any`. A number, a string, a boolean, an array, an object — each is assignable to `unknown`, because `unknown` is the type *every* value fits into. That is the "accepts anything" half, and it is why `unknown` is the honest type for a function parameter or a parsed payload whose shape you do not yet know.

## You can do nothing with it yet

Here is where `unknown` parts ways with `any`. Try to use the value — read a property, call a method — and the compiler stops you cold:

```console runnable
$ cat > use.ts <<'EOF'
const u: unknown = "duck"
console.log(u.toUpperCase())
EOF

$ tsc --noEmit use.ts
use.ts(2,13): error TS18046: 'u' is of type 'unknown'.
```

`TS18046` — `u` is of type `unknown`, so the compiler will not let you call `.toUpperCase()` on it. It does not matter that you can see the value is a string; the *type* is `unknown`, and `unknown` promises nothing. Recall from the start of this module that the identical line on an `any` compiled silently and crashed at runtime. `unknown` turns that runtime crash into a compile-time error you cannot ignore. The safety is the refusal.

The same refusal blocks assignment to a concrete type. An `unknown` will not flow into a `string` the way an `any` did:

```console runnable
$ cat > assign.ts <<'EOF'
const anything: unknown = 42
const list: unknown = [1, 2, 3]
const s: string = anything
EOF

$ tsc --noEmit assign.ts
assign.ts(3,7): error TS2322: Type 'unknown' is not assignable to type 'string'.
```

The first two lines are fine — anything may go *into* `unknown`. The third fails with `TS2322`: `unknown` may not come *out* into a `string` without proof. This is the exact assignment `any` waved through in the previous lesson, and the exact leak `unknown` seals. `unknown` is a one-way valve: everything in, nothing out until you check.

```quiz
id: unknown-vs-any
question: "You have `const u: unknown = getValue()` and want to call `u.trim()`. What does the compiler do?"
options:
  - text: "Reports `TS18046` — you must narrow `u` to a `string` before any operation on it"
    correct: true
  - "Allows it, like `any` would"
  - "Infers `u` is a string from the call"
  - "Reports `TS2322`"
explain: "`unknown` forbids every operation until you narrow. Calling a method on it is `TS18046`. This is the safety `unknown` has and `any` lacks — the same call on an `any` would compile and risk a runtime crash."
```

## Narrow, then everything works

`unknown` is not a dead end — it is a gate. Once you narrow the value with a real runtime check, the compiler knows the type inside that branch and hands back full checking and autocomplete. A `typeof` test is the simplest key:

```console runnable
$ cat > narrow.ts <<'EOF'
function describe(x: unknown): string {
  if (typeof x === "string") {
    return "string of length " + x.length
  }
  if (typeof x === "number") {
    return "number " + x.toFixed(1)
  }
  return "something else"
}
console.log(describe("duck"))
console.log(describe(42))
console.log(describe(true))
EOF

$ node narrow.ts
string of length 4
number 42.0
something else
```

Inside `if (typeof x === "string")`, `x` is a `string`, so `x.length` is allowed and safe; inside the number branch, `x.toFixed(1)` is allowed. The narrowing is ordinary — the same `typeof` logic the [[narrowing]] module covers — but now it is doing real work: it is the toll you pay to get a usable type out of `unknown`. A parameter typed `unknown` forces every caller's value through a check before use, which is exactly what you want at the untyped edges of a program.

```quiz
id: unknown-narrow
question: "After `if (typeof x === \"string\")` where `x: unknown`, what is `x` inside the branch?"
options:
  - text: "`string` — narrowing proves the type, and full checking returns inside the branch"
    correct: true
  - "Still `unknown` — `typeof` does not narrow `unknown`"
  - "`any`"
  - "`never`"
explain: "A `typeof` check narrows `unknown` just as it narrows a union. Inside the true branch the value is `string`, so every string operation is allowed and checked."
```

## Reach for unknown where you reach for any

The rule that falls out of this: wherever you are tempted to write `any` because "it could be anything," write `unknown` instead. Both accept anything; only `unknown` makes you prove the type before you use it, so a mistake is a compile error at the boundary rather than a crash deep in the code. The common homes for `unknown` are the untyped edges — the return of `JSON.parse`, a `catch` binding, a value off the network, a function that truly takes anything. Take it in as `unknown`, narrow or validate it once, and let only typed values past. Validating that boundary data against a real schema is the subject of [[runtime-validation]].

```mistakes
- **Trying to use an `unknown` directly.** Any property access or call is `TS18046`. Narrow with `typeof`, `instanceof`, `in`, or a type guard first.
- **Reaching for `any` when you mean `unknown`.** "Could be anything" is `unknown`. Picking `any` to avoid the narrowing throws away the only thing that makes the value safe.
- **Asserting your way out with `as`.** `u as string` silences `TS18046` without checking, which is just `any` with extra typing. Narrow with a real runtime test instead.
- **Forgetting `unknown` is one-way.** Everything assigns *into* it; nothing assigns *out* of it without narrowing. The `TS2322` on the way out is the feature working.
```

## Practice

```task
id: unknown-gate
title: Take unknown in and narrow it
goal: |
  Work in `~/lab/the-top-and-bottom/unknown`. Write `len.ts` with a function `safeLength(x: unknown): number` that returns `x.length` when `x` is a string and `0` otherwise. Call it with `"duck"` and with `42`, printing each result.

  The output must be exactly:

  ```
  4
  0
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/unknown
hints:
  - 'The parameter is `unknown`, so you must narrow before reading `.length`.'
  - 'Guard with `if (typeof x === "string")`, then `return x.length`.'
  - 'Return `0` for every other type.'
checks:
  - name: It narrows and returns the right lengths
    run: cd /home/learner/lab/the-top-and-bottom/unknown && node len.ts
    expect: |
      4
      0
  - name: The parameter is unknown and it narrows with typeof
    run: cd /home/learner/lab/the-top-and-bottom/unknown && grep -qE 'x[[:space:]]*:[[:space:]]*unknown' len.ts && grep -q 'typeof x === "string"' len.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/unknown
  cat > len.ts <<'EOF'
  function safeLength(x: unknown): number {
    if (typeof x === "string") {
      return x.length
    }
    return 0
  }
  console.log(safeLength("duck"))
  console.log(safeLength(42))
  EOF
  node len.ts
```

```task
id: unknown-refuses
title: Prove unknown refuses an unchecked use
goal: |
  Still in `~/lab/the-top-and-bottom/unknown`, write `raw.ts` with `const raw: unknown = JSON.parse('"hi"')` followed by `console.log(raw.toUpperCase())` with NO narrowing. Confirm the compiler refuses it with `TS18046` — proof that `unknown` blocks the unchecked call that `any` would have allowed.

  Run `tsc --noEmit raw.ts` and confirm it reports the error (does not compile clean).
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/unknown
hints:
  - 'Type the parse result as `unknown`, not `any`.'
  - 'Calling `.toUpperCase()` on an `unknown` is `TS18046`.'
  - 'The check greps the compiler output for the error code.'
checks:
  - name: The unchecked use is rejected with TS18046
    run: cd /home/learner/lab/the-top-and-bottom/unknown && tsc --noEmit raw.ts 2>&1 | grep -q 'TS18046' && echo caught
    expect: caught
solution: |
  cd ~/lab/the-top-and-bottom/unknown
  cat > raw.ts <<'EOF'
  const raw: unknown = JSON.parse('"hi"')
  console.log(raw.toUpperCase())
  EOF
  tsc --noEmit raw.ts
```
