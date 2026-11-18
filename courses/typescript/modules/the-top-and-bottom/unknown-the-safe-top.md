---
id: unknown-the-safe-top
title: "unknown, the safe top"
summary: "`unknown` is the type-safe counterpart of `any`. Every value is assignable to it, but the compiler lets you do nothing with an `unknown` value until you narrow it to a known type. This lesson shows `unknown` accepting values of every type, rejecting a method call with `TS18046` and rejecting an assignment to a concrete type with `TS2322`. Then a `typeof` check narrows the value, and full checking comes back. That is why `unknown`, and not `any`, is the right type for a value that could be anything."
minutes: 24
objectives:
  - "Assign values of any type to `unknown`"
  - "Explain that `unknown` is a top type, so every value is assignable to it"
  - "See `TS18046` when you operate on an `unknown` without narrowing"
  - "See `TS2322` when you assign an `unknown` to a concrete type"
  - "Narrow an `unknown` with `typeof` and regain full checking"
sources:
  - title: "TypeScript Handbook: More on Functions (unknown)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
  - title: "TypeScript 3.0 Release Notes: New unknown top type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-0.html#new-unknown-top-type
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "TSConfig Reference: useUnknownInCatchVariables"
    url: https://www.typescriptlang.org/tsconfig/#useUnknownInCatchVariables
    kind: reference
    note: "The option that types the variable of a `catch` clause as `unknown` instead of `any`. `strict` turns it on, so you check that an error is an `Error` before you read its `message`."
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The handbook chapter on narrowing. It covers `typeof`, `instanceof`, `in` and type guards, the checks that turn an `unknown` into a type that you can use."
---

## A top type that stays safe

A *top type* is a type that every value belongs to, the widest type there is. TypeScript has two, `any`, from the any-and-its-blast-radius lesson, and `unknown`. They accept the same values, and the difference is in what you can do afterwards. `any` turns checking off, so you can do anything with the value and ship the bugs. `unknown` keeps checking on. It accepts any value, but the compiler then rejects every operation on it until you prove what it is.

Start with what the two share. `unknown` accepts a value of any type:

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

$ tsc --noEmit accept.ts

$ echo "exit $?"
exit 0

$ node accept.ts
all assigned
```

`tsc` exits with `0`, so every assignment is legal, as it would be for `any`. A number, a string, a boolean, an array and an object are all assignable to `unknown`, because every value fits into it. `node` then runs the file and prints `all assigned`. This is the half of `unknown` that accepts anything, and it is why `unknown` is the accurate type for a function parameter or parsed data whose shape you do not know yet.

## You can do nothing with it yet

Here `unknown` and `any` part ways. Try to use the value, for example by calling a method on it, and the compiler stops you:

```console runnable
$ cat > use.ts <<'EOF'
const u: unknown = "duck"
console.log(u.toUpperCase())
EOF

$ tsc --noEmit use.ts
use.ts(2,13): error TS18046: 'u' is of type 'unknown'.
```

The position `(2,13)` points at `u`. `TS18046` says that `u` is of type `unknown`, so the compiler does not let you call `.toUpperCase()` on it. It does not matter that you can see that the value is a string. The type is `unknown`, and `unknown` promises nothing. In the any-and-its-blast-radius lesson, a similar call on an `any` compiled without an error and crashed at runtime. `unknown` turns that runtime crash into a compile-time error.

The same rule blocks an assignment to a concrete type. An `unknown` is not assignable to a `string`, while an `any` was:

```console runnable
$ cat > assign.ts <<'EOF'
const anything: unknown = 42
const list: unknown = [1, 2, 3]
const s: string = anything
EOF

$ tsc --noEmit assign.ts
assign.ts(3,7): error TS2322: Type 'unknown' is not assignable to type 'string'.
```

The first two lines are fine, because any value can go into `unknown`. The third line fails with `TS2322` at `(3,7)`, the variable `s`, because an `unknown` cannot go into a `string` without a check. The any-and-its-blast-radius lesson showed `any` letting the same kind of assignment through, and `unknown` closes that leak. Assignment works in one direction only. Every value is assignable to `unknown`, but an `unknown` is assignable only to types that also accept every value, such as `unknown` and `any`, until you narrow it.

```quiz
id: unknown-vs-any
question: "You have `const u: unknown = getValue()` and want to call `u.trim()`. What does the compiler do?"
options:
  - text: "It reports `TS18046`, because you must narrow `u` to a `string` before any operation on it"
    correct: true
  - "It allows the call, because `unknown` behaves like `any`"
  - "It infers that `u` is a string, because only a string has `trim`"
  - "It reports `TS2322`, because `u` is assigned to a string"
explain: "`unknown` forbids every operation until you narrow it, so calling a method on it is `TS18046`. This is the safety that `unknown` has and `any` lacks. The same call on an `any` compiles and can crash at runtime."
```

## Narrow, then everything works

`unknown` is not a dead end. Once you narrow the value with a real runtime check, the compiler knows its type inside that branch and gives back full checking and autocomplete. A `typeof` test is the simplest check:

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

Inside `if (typeof x === "string")`, `x` is a `string`, so `x.length` is allowed and safe, and `"duck"` gives `string of length 4`. Inside the number branch, `x.toFixed(1)` is allowed, and `42` gives `number 42.0` with one decimal place. `true` matches neither check and gives `something else`. The narrowing is the same `typeof` logic that [[narrowing]] covers, and here it is the price of getting a usable type out of `unknown`. A parameter typed `unknown` forces every value through a check before use, which is what you want at the untyped edges of a program.

```quiz
id: unknown-narrow
question: "After `if (typeof x === \"string\")` where `x: unknown`, what is `x` inside the branch?"
options:
  - text: "`string`, because the check proves the type, and full checking returns inside the branch"
    correct: true
  - "Still `unknown`, because `typeof` does not narrow `unknown`"
  - "`any`, because narrowing an `unknown` turns off checking"
  - "`never`, because an `unknown` can never be a string"
explain: "A `typeof` check narrows `unknown` as it narrows a union. Inside the true branch the value is a `string`, so every string operation is allowed and checked."
```

## Use `unknown` where you would write `any`

The rule that follows is simple. Wherever you want to write `any` because a value could be anything, write `unknown` instead. Both accept anything, but only `unknown` makes you prove the type before you use the value, so a mistake is a compile error at the boundary instead of a crash deep in the code. `unknown` belongs at the untyped edges of a program. Typical examples are the result of `JSON.parse`, a value from the network, the variable of a `catch` clause and a parameter that accepts any value. `JSON.parse` returns `any`, so annotate its result as `unknown`. `strict` already types the variable of a `catch` clause as `unknown`. Take the value in as `unknown`, narrow or validate it once, and let only typed values past. [[runtime-validation]] covers checking that data against a real schema.

```mistakes
- **Trying to use an `unknown` directly.** A property access or a call on it is `TS18046`. Narrow it first with `typeof`, `instanceof`, `in` or a type guard.
- **Writing `any` when you mean `unknown`.** A value that could be anything is `unknown`. Choosing `any` to avoid the narrowing throws away the one thing that makes the value safe.
- **Escaping with an `as` assertion.** `u as string` silences `TS18046` without a check, so a wrong guess crashes at runtime, as it would with `any`. Narrow with a real runtime test instead.
- **Forgetting that `unknown` works in one direction.** Every value is assignable to it, but it is not assignable to a concrete type until you narrow it. The `TS2322` on the way out is the rule doing its job.
```

## Practice

```task
id: unknown-gate
title: Take unknown in and narrow it
goal: |
  Work in `~/lab/the-top-and-bottom/unknown`. Write `len.ts` with a function `safeLength(x: unknown): number`. It checks `typeof x === "string"`, returns `x.length` when the check passes and `0` otherwise. Call it with `"duck"` and with `42`, and print each result.

  The check looks for `x: unknown` and `typeof x === "string"` in the file, and the output of `node len.ts` must be exactly:

  ```
  4
  0
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/unknown
hints:
  - 'The parameter is `unknown`, so you must narrow it before you read `.length`.'
  - 'Check with `if (typeof x === "string")`, and then `return x.length`.'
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
  Work in `~/lab/the-top-and-bottom/unknown`. Write `raw.ts` with `const raw: unknown = JSON.parse('"hi"')`, followed by `console.log(raw.toUpperCase())` with no narrowing. The error shows that `unknown` blocks the unchecked call that `any` would allow.

  The check runs `tsc --noEmit raw.ts`, and its output must mention `TS18046`.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/unknown
hints:
  - 'Annotate the parse result as `unknown`, not `any`.'
  - 'Calling `.toUpperCase()` on an `unknown` is `TS18046`.'
  - 'The check searches the compiler output for the error code with `grep`.'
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
