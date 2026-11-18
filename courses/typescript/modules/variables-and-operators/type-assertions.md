---
id: type-assertions
title: Type assertions
summary: "A type assertion, written `value as Type`, tells the compiler to treat a value as a type you claim it has. It is a promise, not a check. No code runs and nothing is converted, so if your claim is wrong the compiler believes you anyway and the bug shows up at runtime. This lesson covers the `as` form and the older angle-bracket form, `as const`, which freezes a value into literal types, and the `as unknown as` escape hatch for an assertion the compiler refuses. Above all, it explains why an assertion comes last, after narrowing and validation."
minutes: 25
objectives:
  - "Assert a type with `as`, and recognize the angle-bracket form"
  - "Explain that an assertion is a compile-time promise, not a runtime conversion"
  - "Freeze a value into literal types with `as const`"
  - "Force a rejected conversion with the `as unknown as` double assertion"
  - "Prefer narrowing and validation, and use an assertion only as a last resort"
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
    note: "The chapter that presents type-checking as a way to find mistakes before runtime. An assertion switches that checking off, which is why it is a last resort."
  - title: "TypeScript 3.4 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html
    kind: reference
    note: "The release that introduced `as const`, with its rules. Literal types are not widened, and object and array literals become `readonly`."
---

## What an assertion is

A type assertion overrides the type the compiler worked out, substituting one you name. You write it with `as`:

```text
const value: unknown = "hello"
const text = value as string
```

What matters most is what this does not do. It does not check anything, it does not convert anything, and it emits no runtime code, because the `as string` disappears when the types are erased. It is a *promise* to the compiler that the value is a `string`. The compiler takes your word and types `text` as `string` from then on. If you are right, all is well. If you are wrong, nothing stops you, and the error moves to runtime, which is what TypeScript otherwise prevents.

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

`tsc` is silent and exits 0, because the compiler believed the assertion that `"hello"` is a `number`. Now run it:

```console runnable
$ node lie.ts
```
```text
TypeError: n.toFixed is not a function
```

The value was a string all along. `toFixed` is a number method, so it does not exist on a string, and the program throws. The assertion did not make `"hello"` a number. It only stopped the compiler from warning you, which leaves the promise for you to keep.

```quiz
id: ta-promise
question: "What does `value as number` do at runtime?"
options:
  - text: "Nothing: it only changes the type the compiler sees"
    correct: true
  - "Converts the value to a number, like `Number(value)`"
  - "Checks that the value is a number and throws if not"
  - "Rounds the value to an integer"
explain: "An assertion emits no runtime code. It is a compile-time promise that changes how the compiler types the value, with no conversion and no check. If the value is not that type, the mistake surfaces later at runtime."
```

## The guard rail, and the angle-bracket form

TypeScript does put one limit on assertions. It rejects a direct assertion between two types that do not overlap, on the assumption that it is a mistake:

```console runnable
$ cat > direct.ts <<'EOF'
const wrong = "hello" as number
EOF

$ tsc --noEmit direct.ts
direct.ts(1,15): error TS2352: Conversion of type 'string' to type 'number' may be a mistake because neither type sufficiently overlaps with the other. If this was intentional, convert the expression to 'unknown' first.
```

`TS2352` rejects `"hello" as number` because a string and a number do not overlap, and the compiler takes that as a sign of a mistake. In the previous example the value was typed `unknown`, which overlaps every type, so that assertion was allowed. The message also names an escape hatch, which the double-assertion section below covers.

There is also an older syntax for the same thing, the *angle-bracket* form, where `<number>value` means the same as `value as number`. You will see it in older code, but prefer `as`. The angle-bracket form collides with JSX syntax and is not allowed in `.tsx` files, so `as` is the one that works everywhere.

## as const: freezing into literal types

One assertion is special and safe: `as const`. It tells the compiler to infer the narrowest possible type for a literal. Literal types are kept instead of widened, and object and array literals become `readonly` all the way down:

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

Without `as const`, `point` would be `{ x: number; y: number }`. With it, each property is `readonly` and typed as its exact literal, so `x` is `1`, not `number`. Use it to turn a literal into a fixed, precise value, such as a lookup table, a tuple of allowed strings or a configuration object you never change. Unlike the assertions above, `as const` cannot lie. The types it produces are the literal values you wrote, so there is no claim about the runtime value that could turn out false. The module [[type-guards-and-assertions]] covers `as const` in more depth.

## as unknown as: the double assertion

When you must force an assertion the compiler rejects with `TS2352`, the message tells you how: go through `unknown` first. Since `unknown` overlaps every type, `value as unknown as Target` is two legal assertions in a row, up to the top type and then down to your target:

```console runnable
$ cat > double.ts <<'EOF'
const el = "42" as unknown as number
console.log(el)
EOF

$ node double.ts
42
```

This compiles and prints `42`, but the value is still the string `"42"`. The assertion changed only the type, so `el` is typed `number` while it holds a string. `as unknown as` tells every reader that you are overriding the type system completely, and it should be rare. Each time you write it, you take full responsibility for a claim the compiler refused to make.

## Assertion is not validation

An assertion is a compile-time claim, and it never inspects the value. When a value's real type is uncertain, such as data from `JSON.parse`, a network response or user input, an assertion is the wrong tool, because a wrong claim becomes a runtime crash. There you want to *narrow* the value with a runtime check, the subject of [[narrowing]], or *validate* it against a schema, the subject of [[runtime-validation]]. Both of those look at the value. Use an assertion only when you know something the compiler cannot, and the value is what you say. It is a last resort, never a first move to quiet an error.

```mistakes
- **Using an assertion to silence an error you do not understand.** `x as Whatever` makes the red squiggle disappear and ships the bug. Find out why the types disagree. Usually there is a real fix.
- **Asserting data of unknown origin.** `JSON.parse(s) as User` promises a shape you never checked. Validate it instead, because an assertion here is a crash waiting for bad input.
- **Confusing an assertion with a conversion.** `x as number` does not parse or round anything. Use `Number(x)` when you need a conversion.
- **Writing `as unknown as` casually.** It overrides the type system entirely. If you need it often, the types are modelled wrong somewhere.
```

## Practice

```task
id: ta-as-const
title: Freeze a lookup into literal types
goal: |
  Work in `~/lab/variables-and-operators/assertions`. Write `status.ts` with a `const STATUS = { ok: 200, notFound: 404 } as const`, then emit a declaration file and confirm the compiler froze the values into `readonly` literal types, with `ok` typed as `200` instead of `number`.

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
  Still in `~/lab/variables-and-operators/assertions`, write `claim.ts` that takes an `unknown` value holding the string `"hi"`, asserts it to a `number` with `as number`, and calls a number method on it, `.toFixed(1)`. The program would crash at runtime, but it must compile cleanly with `tsc --noEmit claim.ts`.

  Run that command and confirm it is silent. It prints nothing and exits 0, which proves the compiler accepted the assertion even though the value is a string.
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/assertions
hints:
  - 'Start from `const v: unknown = "hi"`, then `const n = v as number`.'
  - 'A clean `tsc --noEmit` prints nothing. Run `echo "exit $?"` after it to see the 0.'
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
