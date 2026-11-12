---
id: user-defined-type-guards
title: "User-defined type guards"
summary: "A user-defined type guard is a function whose return type is a type predicate — written `x is T` instead of `boolean` — and the compiler trusts it to narrow a value wherever the function returns true. This lesson writes guards for primitives and for object unions, shows why a plain `boolean` helper narrows nothing, reads the predicate the compiler records in a declaration file, and warns that the compiler never checks the body against the claim, so a guard that lies crashes at runtime exactly like a bad assertion."
minutes: 25
objectives:
  - "Write a function whose return type is a type predicate, `x is T`"
  - "Use a guard to narrow a value inside an `if` branch"
  - "Explain why a helper that returns `boolean` narrows nothing"
  - "Write a guard for an object union"
  - "Recognize that the compiler trusts a guard body without checking it"
sources:
  - title: "TypeScript Handbook: Using type predicates"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
  - title: "TypeScript Handbook: The in operator narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-in-operator-narrowing
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter this module extends. Built-in narrowing (typeof, ===, in, instanceof) covers most cases; a user-defined guard is the escape hatch for a check the compiler has no built-in form for."
  - title: "MDN: in operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/in
    kind: reference
    note: "The runtime operator behind property-based guards: `\"meow\" in pet` is a real check that also narrows the type in TypeScript."
---

## The problem a guard solves

The compiler narrows a union all on its own when you use a check it understands — `typeof`, `===`, `in`, `instanceof`. That is the subject of the [[narrowing]] module. But sometimes the check you need lives in a function: a reusable `isUser`, a validator that inspects three fields, a test the built-in operators cannot express in one line. If you write that check as an ordinary function returning `boolean`, the compiler runs it but learns nothing from the result. A **user-defined type guard** fixes that: it is a function you mark so the compiler narrows the value when the function returns `true`.

The mark is the return type. Instead of `boolean`, you write a **type predicate**: `x is T`, where `x` is the name of a parameter and `T` is the type you are claiming it has.

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/user-defined-type-guards

$ cd ~/lab/type-guards-and-assertions/user-defined-type-guards

$ cat > basic.ts <<'EOF'
function isString(x: unknown): x is string {
  return typeof x === "string"
}
const vals: unknown[] = ["duck", 42, true]
for (const v of vals) {
  if (isString(v)) {
    console.log(v.toUpperCase())
  }
}
EOF

$ node basic.ts
DUCK
```

`isString` returns a boolean at runtime — its body is just `typeof x === "string"`. What the `x is string` return type adds is a message to the compiler: *when this returns true, treat the argument as a `string`.* So inside `if (isString(v))`, `v` is no longer `unknown`; it is `string`, and `v.toUpperCase()` type-checks. Only `"duck"` passes the check at runtime, so only `DUCK` prints.

## Why a plain boolean narrows nothing

Drop the predicate — make the return type the ordinary `boolean` — and the exact same body stops narrowing. The compiler runs the function and throws the answer away:

```console runnable
$ cat > wrong.ts <<'EOF'
function looksLikeString(x: unknown): boolean {
  return typeof x === "string"
}
const u: unknown = "hi"
if (looksLikeString(u)) {
  console.log(u.toUpperCase())
}
EOF

$ tsc --noEmit --strict wrong.ts
wrong.ts(6,15): error TS18046: 'u' is of type 'unknown'.
```

`TS18046` — inside the `if`, `u` is still `unknown`, because `boolean` tells the compiler nothing about `u`. The body is identical to `isString`; the only difference is the return type. That is the whole point of the feature: the predicate, not the code, is what carries the narrowing. Change `boolean` to `u is string` and the error disappears.

```quiz
id: udtg-predicate-vs-boolean
question: "Two functions share the identical body `return typeof x === \"string\"`. One is typed `(x: unknown): boolean`, the other `(x: unknown): x is string`. What is the difference?"
options:
  - text: "The second narrows the argument to `string` where it returns true; the first narrows nothing"
    correct: true
  - "The second runs faster because the compiler skips the check"
  - "The first is invalid syntax"
  - "There is no difference; the return type is cosmetic"
explain: "A type predicate `x is string` is what tells the compiler to narrow the argument in the true branch. A plain `boolean` return value is discarded for narrowing, so the argument keeps its original type."
```

## A guard for an object union

Guards shine on object unions, where you want one reusable test for which member a value is. Write the predicate over the union type and return a check that distinguishes the members:

```console runnable
$ cat > pet.ts <<'EOF'
type Cat = { kind: "cat"; meow: () => string }
type Dog = { kind: "dog"; bark: () => string }
function isCat(a: Cat | Dog): a is Cat {
  return a.kind === "cat"
}
const pet: Cat | Dog = { kind: "cat", meow: () => "mrr" }
if (isCat(pet)) {
  console.log(pet.meow())
} else {
  console.log(pet.bark())
}
EOF

$ node pet.ts
mrr
```

In the `if` branch `pet` is `Cat`, so `pet.meow()` is allowed; in the `else` branch the compiler narrows it the other way, to `Dog`, so `pet.bark()` is allowed there. The guard packaged a one-line discriminant check into a named function you can reuse anywhere a `Cat | Dog` needs splitting.

## The compiler records the predicate

A type predicate is part of the function's public type, so it survives into a declaration file. Emit one and read it:

```console runnable
$ cat > num.ts <<'EOF'
function isNumber(x: unknown): x is number {
  return typeof x === "number"
}
EOF

$ tsc --declaration --emitDeclarationOnly num.ts

$ cat num.d.ts
declare function isNumber(x: unknown): x is number;
```

The `.d.ts` keeps `x is number`, not `boolean`. That matters when you publish a library: consumers get the narrowing, not just a yes/no answer. A guard is as much a part of your API as the types it narrows.

## The compiler trusts you

Here is the catch, and it is the same catch as a type assertion. The compiler checks that the predicate is *well-formed* — that `string` is a real type, that `x` is a parameter — but it does **not** check that the body actually proves the claim. You can write a guard whose body is a lie, and it compiles:

```console runnable
$ cat > lie.ts <<'EOF'
function isString(x: unknown): x is string {
  return typeof x === "number"
}
const v: unknown = 42
if (isString(v)) {
  console.log(v.toUpperCase())
}
EOF

$ tsc --noEmit --strict lie.ts

$ echo "exit $?"
exit 0
```

The guard claims `x is string` but tests for a *number*. The compiler is silent — it took the predicate on faith. Now run it:

```console runnable
$ node lie.ts
```
```text
TypeError: v.toUpperCase is not a function
```

`42` passed the backwards check, the compiler believed `v` was a `string`, and `toUpperCase` does not exist on a number. A guard is a promise, just like `as`: the compiler narrows on your word, and if the word is wrong the bug surfaces at runtime. The discipline is simple — the body of a guard must genuinely verify the type in the predicate. Keep the guard small enough to read in one glance, so the check and the claim obviously match.

```quiz
id: udtg-trust
question: "Does the compiler verify that a guard's body actually proves its `x is T` predicate?"
options:
  - text: "No — it trusts the predicate; a guard whose body checks the wrong thing still compiles and misleads every caller"
    correct: true
  - "Yes — a body that does not prove the type is a compile error"
  - "Only under `strict`"
  - "Only for primitive types"
explain: "A type predicate is a promise, like an assertion. The compiler checks the predicate is well-formed but not that the body supports it, so a wrong guard compiles cleanly and causes a runtime crash where its callers trusted the narrowing."
```

```mistakes
- **Returning `boolean` and expecting narrowing.** A helper typed `(x): boolean` runs but narrows nothing; the value keeps its union type. Write the predicate `x is T` as the return type.
- **A guard body that does not match the predicate.** The compiler does not check it. `x is string` with a body testing for a number compiles and crashes callers. Keep the body honest and small.
- **Naming a non-parameter in the predicate.** `x is T` must name a parameter of the function (or `this`). You cannot write a predicate about an arbitrary expression.
- **Reaching for a guard when a built-in check would do.** Inside one function a plain `typeof`/`in`/`instanceof` already narrows. A guard earns its place when the check is reused or too complex for one operator.
```

## Practice

```task
id: udtg-filter-strings
title: Write a guard and narrow with it
goal: |
  Work in `~/lab/type-guards-and-assertions/user-defined-type-guards`. Write `guard.ts` with a type guard `isString(x: unknown): x is string`, then loop over the array `["duck", 7, "go", null]` typed as `unknown[]` and print the uppercase of each value the guard accepts, one per line.

  The output must be exactly:

  ```
  DUCK
  GO
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/user-defined-type-guards
hints:
  - 'The return type is `x is string`, not `boolean`.'
  - 'Inside `if (isString(it))`, `it` is a `string`, so `it.toUpperCase()` is allowed.'
  - 'Type the array as `unknown[]` so the guard has something to narrow.'
checks:
  - name: The guard narrows and only strings print, uppercased
    run: cd /home/learner/lab/type-guards-and-assertions/user-defined-type-guards && node guard.ts
    expect: |
      DUCK
      GO
  - name: The function uses a type predicate, not a boolean return
    run: cd /home/learner/lab/type-guards-and-assertions/user-defined-type-guards && grep -q 'x is string' guard.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/user-defined-type-guards
  cat > guard.ts <<'EOF'
  function isString(x: unknown): x is string {
    return typeof x === "string"
  }
  const items: unknown[] = ["duck", 7, "go", null]
  for (const it of items) {
    if (isString(it)) {
      console.log(it.toUpperCase())
    }
  }
  EOF
  node guard.ts
```

```task
id: udtg-declaration
title: Confirm the predicate reaches the declaration file
goal: |
  Still in `~/lab/type-guards-and-assertions/user-defined-type-guards`, write `kind.ts` that exports a guard `isNumber(x: unknown): x is number`. Emit a declaration file and confirm the compiler kept the predicate — the `.d.ts` must say `x is number`, not `boolean`.
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/user-defined-type-guards
hints:
  - 'Mark the function `export` so it appears in the `.d.ts`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly kind.ts`.'
  - 'Read `kind.d.ts`; it should contain `x is number`.'
checks:
  - name: The declaration keeps the type predicate
    run: cd /home/learner/lab/type-guards-and-assertions/user-defined-type-guards && tsc --declaration --emitDeclarationOnly kind.ts && grep -q 'x is number' kind.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/user-defined-type-guards
  cat > kind.ts <<'EOF'
  export function isNumber(x: unknown): x is number {
    return typeof x === "number"
  }
  EOF
  tsc --declaration --emitDeclarationOnly kind.ts
  cat kind.d.ts
```
