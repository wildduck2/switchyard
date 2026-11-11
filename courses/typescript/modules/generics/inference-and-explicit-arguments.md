---
id: inference-and-explicit-arguments
title: Inference and explicit arguments
summary: "Most of the time you never write a type argument: the compiler infers it from the values you pass. But inference needs something to read from, and sometimes there is nothing — a type parameter used only in the return type has no argument to infer from, and defaults to `unknown`. This lesson shows where inference comes from, what happens when it has no source, how to supply the type argument explicitly to fix that, and the error you get when one type parameter is shared by two arguments that disagree."
minutes: 24
objectives:
  - "Rely on inference to fill a type argument from the values passed"
  - "See a return-only type parameter default to `unknown` when nothing constrains it"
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
    note: "The other direction of inference — a type flowing in from the surrounding context. Together with argument inference it is how most type arguments get filled without you writing them."
---

## Inference reads from the arguments

When you call a generic function, the compiler works out each type parameter by looking at the values you pass. That is why you almost never write the angle brackets at a call site:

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

`collect(1, 2)` infers `T` as `number` from both arguments, so `same` is `number[]` — no `<number>` written. The second call shows the override: `collect<string | number>(1, "x")` names `T` explicitly as `string | number`, and then both a number and a string fit. The declaration confirms `forcedUnion` is `(string | number)[]`. Inference is the default; the explicit argument is there for when you want to widen past what the values alone would pick.

```console runnable
$ node collect.ts
[ 1, 2 ]
[ 1, 'x' ]
```

## When one parameter is shared and the arguments disagree

Look at `collect<T>(a: T, b: T)` again: both parameters are the *same* `T`. Inference reads `T` from the first argument, then checks the second against it. If they disagree and you did not widen `T` yourself, that is an error — not a silent union:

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

`collect(1, "x")` infers `T` as `number` from `1`, so the second parameter is now `number`, and `"x"` does not fit — `TS2345`. The compiler does not guess that you meant `string | number`; a shared type parameter means "these must be the same type." If you genuinely want both, say so, either by widening `T` explicitly as in the first example, or by giving the two arguments *separate* type parameters so each is inferred on its own.

```quiz
id: ie-shared-param
question: "Why does `collect(1, \"x\")` with `collect<T>(a: T, b: T)` error instead of inferring `string | number`?"
options:
  - text: "Both parameters are the same `T`; it is inferred as `number` from the first argument, and `\"x\"` does not fit"
    correct: true
  - "Generic functions cannot take two arguments"
  - "`collect` is missing a return statement"
  - "Strings are never assignable to a type parameter"
explain: "A single type parameter shared by two parameters means they must be the same type. `T` is inferred as `number` from `1`, so `\"x\"` fails with TS2345. To allow both, widen `T` explicitly (`collect<string | number>`) or use two separate type parameters."
```

## A return-only parameter has nothing to infer from

Inference needs a *source*. When a type parameter appears only in the return type — never in a parameter — there is no argument to read it from, and the compiler falls back to `unknown`:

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

`make()` gives the compiler nothing to infer `T` from — the function takes no arguments — so `guessed` is `unknown[]`, the safe fallback. That is rarely what you want: an `unknown[]` has to be narrowed before you can use its elements. The fix is to **supply the type argument explicitly**: `make<string>()` sets `T` to `string`, and `strings` is `string[]`, ready to push strings onto. This is the main reason to write angle brackets at a call — not because inference is wrong, but because it has no source.

```console runnable
$ node returnonly.ts
[ 'ok' ]
```

```quiz
id: ie-return-only
question: "`const guessed = make()` where `function make<T>(): T[]` gives `guessed` the type `unknown[]`. Why?"
options:
  - text: "`T` appears only in the return type, so there is no argument to infer it from; it defaults to `unknown`"
    correct: true
  - "`make` always returns `unknown[]` regardless of `T`"
  - "The empty array `[]` is typed `unknown[]`"
  - "`T` defaults to `any` when uninferred"
explain: "Inference reads a type parameter from the arguments. `make` has none, and `T` is used only in the return, so nothing constrains it and it falls back to `unknown`. Writing `make<string>()` supplies the missing source."
```

```mistakes
- **Writing `<...>` out of habit.** When the values already determine the type parameter, the explicit argument is noise. Add it only when inference has no source or you want to widen.
- **Expecting a union from a shared parameter.** `pick<T>(a: T, b: T)` with mismatched arguments is TS2345, not `string | number`. Widen `T` yourself or use two parameters.
- **Leaving a return-only parameter uninferred.** `make()` gives `unknown[]`, which you then have to narrow everywhere. Supply the argument: `make<User>()`.
- **Reaching for `as` to fix an `unknown[]`.** An assertion lies about a value you never set the type for. Supply the type argument instead, so the array is genuinely typed from the start.
```

## Practice

```task
id: ie-fix-return-only
title: Fix a return-only type parameter
goal: |
  Work in `~/lab/generics`. Write `emptylist.ts` with `function emptyList<T>(): T[]` returning `[]`. Make two consts: `const guessed = emptyList()` (no argument) and `const nums = emptyList<number>()`; push `1` onto `nums` and print it:

  ```
  [ 1 ]
  ```

  Then emit a declaration file and confirm `guessed` is `unknown[]` (no source to infer from) while `nums` is `number[]` (explicit argument).
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'The body is just `return []`.'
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
  Still in `~/lab/generics`, write `pair.ts` with `function pair<T>(a: T, b: T): T[]` returning `[a, b]`, then call it with a number and a string: `pair(1, "two")`. Confirm the compiler rejects it — a shared type parameter means the two arguments must be the same type.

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
