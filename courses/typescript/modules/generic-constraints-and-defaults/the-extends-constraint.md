---
id: the-extends-constraint
title: "The extends constraint"
summary: "A bare type parameter `T` could be anything, so the compiler lets you do almost nothing with it — not even read `.length`, because not every type has one. A constraint fixes that: `T extends { length: number }` promises every `T` has a `length`, so the body can read it, and inference still keeps the exact type each call passes in. This lesson writes a constrained generic, reads the signature the compiler records, and watches a call that breaks the promise fail at the call site with `TS2345`, while a bad explicit type argument fails with `TS2344`."
minutes: 25
objectives:
  - "Explain why an unconstrained type parameter exposes almost no members"
  - "Bound a type parameter with `T extends Shape` so the body can use that shape"
  - "Keep the precise per-call type that inference still provides under a constraint"
  - "Read the constraint in an emitted declaration file"
  - "Tell the call-site error `TS2345` from the type-argument error `TS2344`"
sources:
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
  - title: "TypeScript Handbook: Generic types"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-types
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The chapter this module extends. Read the first half for type parameters and inference; this lesson picks up at the constraint, the `extends` clause that bounds what a parameter can be."
  - title: "MDN: length (String)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/length
    kind: reference
    note: "The runtime property the examples read. Strings and arrays both carry a numeric `length`, which is exactly the shape the constraint `{ length: number }` names."
---

## A free type parameter can do almost nothing

A type parameter with no bound is a promise that the value could be *any* type at all — a string, a number, a function, `null`. The compiler holds you to that promise: inside the function it lets you use only what *every* possible type supports. That is very little. The moment you reach for a member, the compiler stops you, because it cannot know the member exists.

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/extends
$ cd ~/lab/generic-constraints-and-defaults/extends
$ cat > nocon.ts <<'EOF'
function longest<T>(a: T, b: T): T {
  return a.length >= b.length ? a : b
}
EOF
$ tsc --noEmit nocon.ts
nocon.ts(2,12): error TS2339: Property 'length' does not exist on type 'T'.
nocon.ts(2,24): error TS2339: Property 'length' does not exist on type 'T'.
```

`TS2339` twice, once for each `.length`. The body wants to compare lengths, but `T` is unbounded: a caller could pass a `number`, and numbers have no `length`. The compiler is not being fussy — it is refusing a read that would be a runtime `undefined` for some of the types `T` allows. An unconstrained parameter is maximally flexible and therefore maximally useless inside the body.

## extends names the shape you need

A **constraint** narrows what `T` is allowed to be. You write it with `extends` right after the parameter name: `T extends Shape` means "`T` can be any type, as long as it is assignable to `Shape`." Now the compiler knows every `T` has at least that shape, so the body may use it.

```console runnable
$ cat > con.ts <<'EOF'
function longest<T extends { length: number }>(a: T, b: T): T {
  return a.length >= b.length ? a : b
}
console.log(longest("hello", "hi"))
console.log(longest([1, 2, 3], [4, 5]))
EOF
$ node con.ts
hello
[ 1, 2, 3 ]
```

`T extends { length: number }` is the whole fix. Inside the body, `a.length` and `b.length` are now legal, because every allowed `T` is guaranteed to have a numeric `length`. At the two calls, `T` is inferred as `string` for the first and `number[]` for the second — both satisfy the constraint, both run, and `"hello"` (length 5) and `[1, 2, 3]` (length 3) win their comparisons.

Note what the constraint did **not** cost you. It did not flatten the argument to `{ length: number }`. The next section proves that.

## The constraint bounds, inference still sharpens

A constraint is a floor, not a ceiling. It says `T` is *at least* `{ length: number }`; inference is still free to pin `T` to the exact type each call passes. Emit a declaration file and read both facts at once:

```console runnable
$ cat > sharp.ts <<'EOF'
function longest<T extends { length: number }>(a: T, b: T): T {
  return a.length >= b.length ? a : b
}
const s = longest("hello", "hi")
const arr = longest([1, 2, 3], [4, 5])
EOF
$ tsc --declaration --emitDeclarationOnly sharp.ts
$ cat sharp.d.ts
declare function longest<T extends {
    length: number;
}>(a: T, b: T): T;
declare const s: string;
declare const arr: number[];
```

The signature records the bound — `T extends { length: number }`. But `s` is typed `string`, not `{ length: number }`, and `arr` is `number[]`. Because the return type is `T` and `T` was inferred as the caller's real type, the full type survives the round trip. This is the point of a constraint over a plain parameter type: `function longest(a: { length: number })` would also compile, but it would return `{ length: number }` and you would lose `.toUpperCase()` on the result. The generic keeps the link between what goes in and what comes out.

```quiz
id: gc-why-constrain
question: "Why does `function f<T>(x: T) { return x.length }` fail to compile?"
options:
  - text: "`T` is unconstrained, so it could be a type with no `length`; the compiler only allows members every possible `T` has"
    correct: true
  - "`length` is a reserved word in a generic"
  - "Generic functions cannot read properties at all"
  - "`T` must be written `<T extends any>` to read any member"
explain: "An unbounded `T` admits every type, including ones with no `length`, so reading `.length` would be unsafe for some of them. A constraint `T extends { length: number }` promises the member exists and unlocks it."
```

## Two different errors: TS2345 and TS2344

Break the constraint and the compiler complains — but *where* and *which error* depends on how you break it. Pass a value whose type does not fit, and the error lands at the **argument**, as `TS2345`:

```console runnable
$ cat > badcall.ts <<'EOF'
function longest<T extends { length: number }>(a: T, b: T): T {
  return a.length >= b.length ? a : b
}
longest(3, 4)
EOF
$ tsc --noEmit badcall.ts
badcall.ts(4,9): error TS2345: Argument of type 'number' is not assignable to parameter of type '{ length: number; }'.
```

`3` is a `number`, numbers have no `length`, so the argument does not match what the constraint requires of the parameter — `TS2345`, the ordinary argument-mismatch error, pointing at the `3`.

A different error appears when you name the type yourself with an **explicit type argument** on a generic that has a constraint. Here the compiler checks the type you wrote directly against the bound, and a mismatch is `TS2344`:

```console runnable
$ cat > badarg.ts <<'EOF'
interface Box<T extends { length: number }> {
  value: T
}
type Good = Box<string>
type Bad = Box<number>
EOF
$ tsc --noEmit badarg.ts
badarg.ts(5,16): error TS2344: Type 'number' does not satisfy the constraint '{ length: number; }'.
```

`Box<string>` is fine — `string` has a `length`. `Box<number>` is `TS2344`: the explicit type argument `number` *does not satisfy the constraint*. Read the two errors as a pair: `TS2345` is "this **value** does not fit the parameter," `TS2344` is "this **type** does not satisfy the constraint." Same underlying rule, reported at the value or at the type depending on which one you supplied.

```quiz
id: gc-2344-vs-2345
question: "You see `TS2344: Type 'number' does not satisfy the constraint`. What did you most likely write?"
options:
  - text: "An explicit type argument, like `Box<number>`, where `Box`'s parameter is constrained"
    correct: true
  - "A call passing a `number` value to a constrained parameter"
  - "A return type that is too wide"
  - "A missing `extends` clause"
explain: "`TS2344` is the type-argument error: a type you named explicitly fails the constraint. The value-level version, where an argument's type does not fit the parameter, is `TS2345`."
```

```mistakes
- **Leaving a parameter unconstrained and then using its members.** `x.length` on a bare `T` is `TS2339`. Add `T extends { length: number }` so the member is guaranteed.
- **Replacing the generic with the constraint type.** `function f(x: { length: number })` compiles but returns the wide shape and throws away the caller's real type. Keep `<T extends ...>` when the return depends on the input.
- **Confusing `TS2344` with `TS2345`.** `TS2344` is a bad explicit type argument; `TS2345` is a bad value argument. The fix is the same idea — satisfy the constraint — but you look at the type or the value accordingly.
- **Thinking a constraint narrows the inferred type.** It is only a lower bound. `T extends { length: number }` still infers `string` or `number[]` per call; it does not collapse `T` to `{ length: number }`.
```

## Practice

```task
id: gc-constrain-length
title: Constrain a parameter so a member is legal
goal: |
  Work in `~/lab/generic-constraints-and-defaults/extends`. Write `size.ts` with a generic function `describe<T extends { length: number }>(x: T): string` that returns the string `"len=" + x.length`. Call it on `"duck"` and on `[1, 2, 3, 4, 5]` and print each result, one per line.

  The output must be exactly:

  ```
  len=4
  len=5
  ```
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/extends
hints:
  - 'The bound goes right after the name: `<T extends { length: number }>`.'
  - 'Inside the body, `x.length` is legal because the constraint guarantees it.'
  - 'Both a string and an array satisfy `{ length: number }`.'
checks:
  - name: It prints the two lengths
    run: cd /home/learner/lab/generic-constraints-and-defaults/extends && node size.ts
    expect: |
      len=4
      len=5
  - name: The parameter is constrained with extends
    run: cd /home/learner/lab/generic-constraints-and-defaults/extends && grep -q 'extends' size.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/extends
  cat > size.ts <<'EOF'
  function describe<T extends { length: number }>(x: T): string {
    return "len=" + x.length
  }
  console.log(describe("duck"))
  console.log(describe([1, 2, 3, 4, 5]))
  EOF
  node size.ts
```

```task
id: gc-watch-2345
title: Watch a broken constraint fail at the call
goal: |
  Still in `~/lab/generic-constraints-and-defaults/extends`, write `fail.ts` with the same `describe<T extends { length: number }>(x: T): string` function, then call it once on the number `42`. Confirm the compiler rejects the call with `TS2345` — the value does not fit the constrained parameter.

  Run `tsc --noEmit fail.ts` and capture the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/extends
hints:
  - 'A `number` has no `length`, so `describe(42)` breaks the constraint.'
  - 'The error is `TS2345`, reported at the argument, not `TS2344`.'
  - 'Capture the compiler output to a file or read it directly.'
checks:
  - name: The call is rejected with TS2345
    run: cd /home/learner/lab/generic-constraints-and-defaults/extends && tsc --noEmit fail.ts 2>&1 | grep -q 'TS2345' && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/extends
  cat > fail.ts <<'EOF'
  function describe<T extends { length: number }>(x: T): string {
    return "len=" + x.length
  }
  describe(42)
  EOF
  tsc --noEmit fail.ts
```
