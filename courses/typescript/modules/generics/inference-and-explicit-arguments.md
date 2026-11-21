---
id: inference-and-explicit-arguments
title: Inference and explicit arguments
summary: "Most of the time you never write a type argument, because the compiler infers it from the values you pass. Inference needs something to read from, though, and a type parameter used only in the return type has no argument to infer from, so it falls back to `unknown`. This lesson shows where inference comes from, what happens when it has no source, how to supply the type argument explicitly and the error you get when two arguments share one type parameter but disagree."
minutes: 24
objectives:
  - "Rely on inference to fill a type argument from the values passed"
  - "See a return-only type parameter fall back to `unknown` when nothing else sets it"
  - "Supply a type argument explicitly in angle brackets to override inference"
  - "Force a union explicitly when you want several types in one call"
  - "Read the TS2345 error when two arguments share a parameter but disagree"
sources:
  - title: "TypeScript Handbook: Working with Generic Type Variables"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#working-with-generic-type-variables
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
  - title: "TypeScript Handbook: The unknown type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
resources:
  - title: "TypeScript Handbook: Generic Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-functions
    kind: docs
    note: "Where explicit type arguments are introduced. This lesson is about when inference needs that help and when it does not."
  - title: "TypeScript Handbook: Contextual Typing"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html#contextual-typing
    kind: reference
    note: "Inference in the other direction, where a type flows in from the surrounding code. Together with argument inference, it fills in most type arguments without you writing them."
---

## Inference reads from the arguments

When you call a generic function, the compiler works out each type parameter from the values you pass, which is why you rarely write angle brackets at a call:

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > collect.ts <<'EOF'
function collect<T>(a: T, b: T): T[] {
  return [a, b]
}

const same = collect(1, 2)
const forcedUnion = collect<string | number>(1, "x")

console.log(same)
console.log(forcedUnion)
EOF

$ tsc --declaration --emitDeclarationOnly collect.ts

$ cat collect.d.ts
declare function collect<T>(a: T, b: T): T[];
declare const same: number[];
declare const forcedUnion: (string | number)[];
```

`collect(1, 2)` infers `T` as `number` from both arguments, so `same` is `number[]` without a `<number>` anywhere. The second call overrides inference. `collect<string | number>(1, "x")` sets `T` to `string | number`, so both a number and a string fit, and the declaration shows `forcedUnion` as `(string | number)[]`. Inference is the normal path, and an explicit argument is for when you want a wider type than the values alone would give.

```console runnable
$ node collect.ts
[ 1, 2 ]
[ 1, 'x' ]
```

## When one parameter is shared and the arguments disagree

In `collect<T>(a: T, b: T)`, both parameters share one `T`. If the arguments disagree and you did not widen `T` yourself, the result is an error and not a union:

```console runnable
$ cat > mismatch.ts <<'EOF'
function collect<T>(a: T, b: T): T[] {
  return [a, b]
}

const bad = collect(1, "x")
EOF

$ tsc --noEmit mismatch.ts
mismatch.ts(5,24): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

Inference collects a candidate from each argument, `number` from `1` and `string` from `"x"`. It does not join them into a union. Neither candidate covers the other, so it keeps the first, `number`, and then `"x"` fails the check with `TS2345`. Swap the arguments and the error flips, with `string` kept and the `1` rejected. A shared type parameter says the two arguments have the same type. If you want both, say so, either by widening `T` explicitly as in the first example or by giving the two arguments separate type parameters, so each is inferred on its own.

```quiz
id: ie-shared-param
question: "Why does `collect(1, \"x\")` with `collect<T>(a: T, b: T)` error instead of inferring `string | number`?"
options:
  - text: "Both parameters share one `T`, inference picks `number` from the first argument and `\"x\"` does not fit"
    correct: true
  - "`T` is inferred as `string | number`, but an array cannot hold a union"
  - "A type parameter can only be inferred from one argument"
  - "`\"x\"` is a literal type, which never matches a type parameter"
explain: "One type parameter shared by two parameters means the arguments must have the same type. Inference does not form a union from the candidates `number` and `string`. It keeps `number` from `1`, so `\"x\"` fails with TS2345. To allow both, widen `T` explicitly with `collect<string | number>` or use two separate type parameters."
```

## A return-only parameter has nothing to infer from

Inference needs a source. When a type parameter appears only in the return type and in no parameter, there is no argument to read it from, and the compiler falls back to `unknown`:

```console runnable
$ cat > returnonly.ts <<'EOF'
function make<T>(): T[] {
  return []
}

const guessed = make()
const strings = make<string>()

strings.push("ok")
console.log(strings)
EOF

$ tsc --declaration --emitDeclarationOnly returnonly.ts

$ cat returnonly.d.ts
declare function make<T>(): T[];
declare const guessed: unknown[];
declare const strings: string[];
```

`make()` takes no arguments, so the compiler has nothing to infer `T` from, and `guessed` is `unknown[]`, the safe fallback. That is rarely what you want, because every element of an `unknown[]` has to be narrowed before use. The fix is to supply the type argument explicitly. `make<string>()` sets `T` to `string`, so `strings` is `string[]` and accepts the `push("ok")`. This is the main reason to write angle brackets at a call, when inference has no source at all.

```console runnable
$ node returnonly.ts
[ 'ok' ]
```

```quiz
id: ie-return-only
question: "`const guessed = make()` where `function make<T>(): T[]` gives `guessed` the type `unknown[]`. Why?"
options:
  - text: "`T` appears only in the return type, so there is no argument to infer it from and it falls back to `unknown`"
    correct: true
  - "`make` always returns `unknown[]` regardless of `T`"
  - "The empty array `[]` is typed `unknown[]`"
  - "`T` defaults to `any` when uninferred"
explain: "Inference reads a type parameter from the arguments. `make` has none, and `T` is used only in the return type, so nothing sets it and it falls back to `unknown`. Writing `make<string>()` supplies the missing source."
```

```mistakes
- **Writing `<...>` out of habit.** When the values already determine the type parameter, an explicit argument only repeats them. Add it when inference has no source or when you want a wider type.
- **Expecting a union from a shared parameter.** `collect(1, "x")` is TS2345, not a `string | number` result. Widen `T` yourself or use two type parameters.
- **Leaving a return-only parameter uninferred.** `make()` gives `unknown[]`, which you then have to narrow everywhere. Supply the argument, as in `make<User>()`.
- **Fixing an `unknown[]` with `as`.** An assertion claims a type that nothing checked. Supply the type argument instead, so the array has the right type from the start.
- **Trusting a return-only parameter on real data.** `function parse<T>(json: string): T` lets each caller choose `T`, and nothing checks the parsed value against it, so it works like a type assertion. `make` is safe only because an empty array fits any element type.
```

## Practice

```task
id: ie-fix-return-only
title: Fix a return-only type parameter
goal: |
  Work in `~/lab/generics`. Write `emptylist.ts` with `function emptyList<T>(): T[]` returning `[]`. Make two constants, `const guessed = emptyList()` with no type argument and `const nums = emptyList<number>()`. Push `1` onto `nums` and print it:

  ```
  [ 1 ]
  ```

  Then emit a declaration file and confirm that `guessed` is `unknown[]`, since it had nothing to infer from, and that `nums` is `number[]` from the explicit argument.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'The body is `return []`.'
  - '`emptyList()` has nothing to infer `T` from, so it is `unknown[]`.'
  - '`emptyList<number>()` supplies the argument explicitly.'
checks:
  - name: The explicitly-typed list prints
    run: cd /home/learner/lab/generics && node emptylist.ts
    expect: '[ 1 ]'
  - name: The uninferred call is unknown while the explicit call is number
    run: cd /home/learner/lab/generics && tsc --declaration --emitDeclarationOnly emptylist.ts && grep -q 'unknown\[\]' emptylist.d.ts && grep -q 'number\[\]' emptylist.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generics
  cat > emptylist.ts <<'EOF'
  function emptyList<T>(): T[] {
    return []
  }

  const guessed = emptyList()
  const nums = emptyList<number>()
  nums.push(1)
  console.log(nums)
  EOF
  node emptylist.ts
  tsc --declaration --emitDeclarationOnly emptylist.ts
  cat emptylist.d.ts
```

```task
id: ie-shared-mismatch
title: Watch a shared parameter reject a mismatch
goal: |
  Still in `~/lab/generics`, write `pair.ts` with `function pair<T>(a: T, b: T): T[]` returning `[a, b]`, then call it with a number and a string, as `pair(1, "two")`. The compiler should reject the call, because a shared type parameter means the two arguments must have the same type.

  Run `tsc --noEmit pair.ts` and confirm the error is `TS2345`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Both parameters use the same `T`.'
  - '`T` is inferred as `number` from `1`, so `"two"` fails.'
  - 'The error code is TS2345.'
checks:
  - name: The disagreeing arguments are rejected
    run: cd /home/learner/lab/generics && tsc --noEmit pair.ts 2>&1 | grep -q 'TS2345' && echo caught
    expect: caught
solution: |
  cd ~/lab/generics
  cat > pair.ts <<'EOF'
  function pair<T>(a: T, b: T): T[] {
    return [a, b]
  }

  const bad = pair(1, "two")
  EOF
  tsc --noEmit pair.ts
```
