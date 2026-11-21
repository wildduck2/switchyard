---
id: the-extends-constraint
title: "The extends constraint"
summary: "A bare type parameter `T` could be any type, so the compiler lets you do almost nothing with it, not even read `.length`, because not every type has one. A constraint fixes that. `T extends { length: number }` promises that every `T` has a `length`, so the body can read it, and inference still keeps the exact type each call passes in. This lesson writes a constrained generic, reads the signature the compiler records and shows the two errors for breaking a constraint, `TS2345` for a bad argument and `TS2344` for a bad explicit type argument."
minutes: 25
objectives:
  - "Explain why an unconstrained type parameter exposes almost no members"
  - "Bound a type parameter with `T extends Shape` so the body can use that shape"
  - "Keep the exact type that inference provides at each call under a constraint"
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
    note: "The chapter this module builds on. Its first half covers type parameters and inference, and this lesson picks up at constraints, the `extends` clause that limits what a parameter can be."
  - title: "MDN: length (String)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/length
    kind: reference
    note: "The runtime property the examples read. Strings and arrays both have a numeric `length`, which is the shape the constraint `{ length: number }` names."
---

## A free type parameter can do almost nothing

A type parameter with no bound means the value could be any type at all, such as a string, a number, a function or `null`. Inside the function, the compiler lets you use only what every one of those types supports, which is very little. Read a member and the compiler stops you, because it cannot know the member exists:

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

There is one `TS2339` for each `.length`. The body compares lengths, but `T` has no bound, so a caller could pass a `number`, which has no `length`, or `null`, where reading any property throws. A type parameter with no bound accepts every type, so the body can do almost nothing with it.

## extends names the shape you need

A *constraint* limits what `T` is allowed to be. You write it with `extends` after the parameter name, and `T extends Shape` means that `T` can be any type assignable to `Shape`. The compiler then knows every `T` has at least that shape, so the body can use it:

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

Adding `extends { length: number }` is the whole fix. In the body, `a.length` and `b.length` are now legal, because every allowed `T` has a numeric `length`. At the two calls, `T` is inferred as `string` for the first and `number[]` for the second. Both satisfy the constraint, so both run, and `"hello"`, with length 5, and `[1, 2, 3]`, with length 3, win their comparisons.

The constraint did not flatten the argument to `{ length: number }`, as the next section shows.

## Inference still picks the exact type

A constraint says what every `T` must provide, a `length` here, and inference is still free to set `T` to the exact type each call passes. A declaration file shows both at once:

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

The signature records the constraint, `T extends { length: number }`. But `s` is typed `string`, not `{ length: number }`, and `arr` is `number[]`. The return type is `T`, and `T` was inferred as the type the caller passed, so that full type comes back out. `s` is `string` and not `"hello" | "hi"` because two different literals widen to `string`. A plain parameter type would lose all this. `function longest(a: { length: number }, b: { length: number })` also compiles, but it returns `{ length: number }`, so `.toUpperCase()` on the result would fail. The generic keeps the link between what goes in and what comes out.

```quiz
id: gc-why-constrain
question: "Why does `function f<T>(x: T) { return x.length }` fail to compile?"
options:
  - text: "`T` is unconstrained, so it could be a type with no `length`, and the compiler only allows members every possible `T` has"
    correct: true
  - "The function has no return type annotation"
  - "Generic functions cannot read properties at all"
  - "`T` must be written `<T extends any>` to read any member"
explain: "An unbounded `T` admits every type, including ones with no `length`, so reading `.length` would be unsafe for some of them. A constraint `T extends { length: number }` promises the member exists, so the read is allowed."
```

## Two different errors: TS2345 and TS2344

Break the constraint and the compiler reports an error, but where it lands and which code it has depend on how you broke it. Pass a value whose type does not fit, and the error lands on the argument, as `TS2345`:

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

`3` is a `number`, which has no `length`, so the argument does not match what the constraint requires. The error is `TS2345`, the ordinary argument mismatch, pointing at the `3`. When the arguments break the constraint, the compiler uses the constraint itself for `T`, which is why the message names the parameter type as `{ length: number; }`.

A different error appears when you write the type argument yourself for a constrained generic. The compiler checks the type you wrote directly against the constraint, and a mismatch is `TS2344`:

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

`Box<string>` is fine, because `string` has a `length`. `Box<number>` is `TS2344`, because the type argument `number` does not satisfy the constraint. The two errors come from the same rule. `TS2345` says a value does not fit the parameter, and `TS2344` says a type does not satisfy the constraint, depending on whether you supplied a value or a type.

```quiz
id: gc-2344-vs-2345
question: "You see `TS2344: Type 'number' does not satisfy the constraint`. What did you most likely write?"
options:
  - text: "An explicit type argument, like `Box<number>`, where `Box`'s parameter is constrained"
    correct: true
  - "A call passing a `number` value to a constrained parameter"
  - "A function body that reads a member the constraint does not list"
  - "A missing `extends` clause"
explain: "`TS2344` is the type-argument error, raised when a type you wrote fails the constraint. The value-level version, where an argument's type does not fit the parameter, is `TS2345`."
```

```mistakes
- **Leaving a parameter unconstrained and then using its members.** `x.length` on a bare `T` is `TS2339`. Add `T extends { length: number }` so the member is guaranteed.
- **Replacing the generic with the constraint type.** `function f(x: { length: number })` compiles but returns the wide shape and throws away the caller's real type. Keep `<T extends ...>` when the return depends on the input.
- **Confusing `TS2344` with `TS2345`.** `TS2344` is a bad explicit type argument, and `TS2345` is a bad value argument. Either way the fix is to satisfy the constraint, by changing the type you wrote or the value you passed.
- **Thinking a constraint replaces the inferred type.** A constraint only says what `T` must provide. `T extends { length: number }` still infers `string` or `number[]` at each call and does not collapse `T` to `{ length: number }`.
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
  - 'The constraint goes right after the name, as in `<T extends { length: number }>`.'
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
  Still in `~/lab/generic-constraints-and-defaults/extends`, write `fail.ts` with the same `describe<T extends { length: number }>(x: T): string` function, then call it once on the number `42`. The compiler should reject the call with `TS2345`, because the value does not fit the constrained parameter.

  Run `tsc --noEmit fail.ts` and read the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/extends
hints:
  - 'A `number` has no `length`, so `describe(42)` breaks the constraint.'
  - 'The error is `TS2345`, reported at the argument, not `TS2344`.'
  - 'Run `tsc --noEmit fail.ts` and look for `TS2345` in its output.'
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
