---
id: typeof-narrowing
title: typeof narrowing
summary: "On a value typed `string | number` you may use only the members both types share, so `x.toUpperCase()` is a compile error on the union. The fix is to test `typeof x === \"string\"`. Inside that branch the compiler knows `x` is a `string` and allows string members, and in the other branch it knows `x` is a `number`. This is narrowing, where the compiler shrinks a union to one member along the branch your test proves you are on. This lesson builds a `typeof` guard, reads the narrowed type the compiler reports in each branch and covers the one value `typeof` cannot tell apart."
minutes: 22
objectives:
  - "Explain why a union only exposes members shared by every member"
  - "Split a `string | number` union with a `typeof` guard"
  - "Read the narrowed type the compiler reports in each branch"
  - "List the strings `typeof` returns and the one it gets wrong"
  - "Know that `typeof null` is `\"object\"`, so `typeof` cannot screen out `null`"
sources:
  - title: "TypeScript Handbook: typeof type guards"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#typeof-type-guards
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
  - title: "TypeScript Handbook: Union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter this module follows, from `typeof` guards through `in`, `instanceof` and discriminated unions, with every form of narrowing on one page."
  - title: "MDN: typeof (the operand table)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof#description
    kind: reference
    note: "The exact string `typeof` returns for every kind of value, including the historical `typeof null === \"object\"` that this lesson warns about."
---

## A union only shares what every member shares

A union type like `string | number` says a value is one of those types, but the compiler does not know which one on any given line. So it allows only the members that both types have. `toString()` is fine, because both have it. `toUpperCase()` is a `string` method that a `number` does not have, so calling it on the union is an error:

```console runnable
$ mkdir -p ~/lab/narrowing/typeof

$ cd ~/lab/narrowing/typeof

$ cat > describe-broken.ts <<'EOF'
function describe(x: string | number): string {
  return x.toUpperCase()
}
EOF

$ tsc --noEmit describe-broken.ts
describe-broken.ts(2,12): error TS2339: Property 'toUpperCase' does not exist on type 'string | number'.
  Property 'toUpperCase' does not exist on type 'number'.
```

The error has two lines. `TS2339` means the property does not exist, and the second line says why: `toUpperCase` is missing on `number`, one member of the union. The compiler refuses a call that would crash as soon as `x` is a number. [[unions-and-literals]] introduced unions, and this lesson is about getting out of one safely.

## typeof splits the union

JavaScript's `typeof` operator returns a string naming a value's type at runtime, such as `"string"`, `"number"` or `"boolean"`. TypeScript understands these checks. When you test `typeof x === "string"`, the compiler *narrows* `x` to `string` inside the `if`, and to the rest of the union wherever the test failed:

```console runnable
$ cat > describe.ts <<'EOF'
function describe(x: string | number): string {
  if (typeof x === "string") {
    return x.toUpperCase()
  }
  return x.toFixed(2)
}
console.log(describe("duck"))
console.log(describe(3.14159))
EOF

$ tsc --noEmit describe.ts
```

`tsc` prints nothing, so the file type-checks. Inside `if (typeof x === "string")`, `x` is a `string`, so `x.toUpperCase()` is allowed. Past the `if`, the only possibility left is `number`, so `x.toFixed(2)` is allowed there with no further test. Run it:

```console runnable
$ node describe.ts
DUCK
3.14
```

`"duck"` took the string branch and came back uppercased. `3.14159` took the number branch, and `toFixed(2)` rounded it to `3.14`. One function handles two types, each with the members only that type has, and with no cast anywhere. That is narrowing: the compiler reads a runtime check as a fact about the type.

## Reading the narrowed type

You do not have to take it on trust that `x` becomes a `number` after the `if`. The compiler will tell you, with an error that names the narrowed type. Put a string-only call where `x` is a number and read the error:

```console runnable
$ cat > prove.ts <<'EOF'
function describe(x: string | number): string {
  if (typeof x === "string") {
    return x.toUpperCase()
  }
  return x.toUpperCase()
}
EOF

$ tsc --noEmit prove.ts
prove.ts(5,12): error TS2339: Property 'toUpperCase' does not exist on type 'number'.
```

On line 5 the error names plain `'number'`, not `'string | number'`. The first branch handled and returned the string case, so by line 5 the compiler has narrowed `x` to the one member that is left. An error message shows what the compiler believes on any line. When you are unsure of a narrowed type, write a wrong call on purpose and read which type the error names.

```quiz
id: tn-why-union-error
question: "Why does `x.toUpperCase()` fail when `x` is `string | number`?"
options:
  - text: "Because `toUpperCase` exists on `string` but not on `number`, so the union does not have it"
    correct: true
  - "Because `toUpperCase` is spelled wrong"
  - "Because a union type has no methods at all"
  - "Because the return type `string` forbids any `number` in the body"
explain: "On a union you may use only the members every member has. `number` has no `toUpperCase`, so calling it on `string | number` is TS2339. Narrow to `string` first and the method becomes available."
```

```quiz
id: tn-else-branch
question: "After `if (typeof x === \"string\") { return ... }`, what is the type of `x` on the next line, given `x` started as `string | number`?"
options:
  - text: "`number`, because the string case was handled and returned, so only `number` is left"
    correct: true
  - "`string | number`, because narrowing applies only inside the `if`"
  - "`string`, because the last check tested for a string"
  - "`unknown`, because the compiler loses track after a `return`"
explain: "Because the `if` branch returns, control reaches the next line only when `x` was not a string. The compiler removes `string` from the union, leaving `number`. This is control-flow analysis, which a later lesson in this module covers."
```

## The one typeof cannot tell apart

`typeof` is a blunt tool, and `null` is where it fails. For historical reasons, `typeof null` is `"object"`, not `"null"`. So `typeof x === "object"` is true for a real object and for `null`, and a `typeof` test can never single out `null`:

```console
> typeof null
'object'
> typeof {}
'object'
> typeof []
'object'
```

That is a runtime fact of JavaScript, covered in [[values-and-primitive-types]]. For narrowing it means `typeof x === "object"` does not prove you have a usable object, because `null` passes the test and `null.whatever` throws. TypeScript knows this, so after the test the narrowed type still includes `null`, and reading a property is `TS18047`, `'x' is possibly 'null'`. To remove `null` you use a truthiness or equality check, which the next lesson covers. `typeof` returns one of eight strings, `"string"`, `"number"`, `"bigint"`, `"boolean"`, `"symbol"`, `"undefined"`, `"object"` and `"function"`, and they are worth memorizing. There is no `"array"` and no `"null"`.

```mistakes
- **Using `typeof x === "object"` to confirm an object.** `null` also reports `"object"`, so `null` passes the test. Check `x !== null` as well, or narrow another way.
- **Expecting `typeof` to name an array.** Arrays report `"object"`. Use `Array.isArray(x)` when you need to single out an array.
- **Writing the type string wrong.** It is `"number"`, not `"Number"`, and `"undefined"`, not `"undefine"`. The compiler catches the typo as `TS2367`, because `typeof` can return only eight strings, and the message lists them. Plain JavaScript would run the comparison and never enter the branch.
- **Expecting narrowing to last past the branch.** Inside the `if`, `x` is narrowed. After an `if` that does not return or throw, `x` is the full union again. Only a branch that returns or throws narrows the code below it.
```

## Practice

```task
id: tn-format
title: Format a string-or-number id
goal: |
  Work in `~/lab/narrowing/typeof`. Write `format.ts` with a function `format(id: string | number): string` that returns the id uppercased when it is a string (`id.toUpperCase()`) and padded to four digits when it is a number (`id.toString().padStart(4, "0")`). Use a `typeof` guard.

  Confirm it type-checks with `tsc --noEmit format.ts`, then print `format("ab")` and `format(7)`:

  ```
  AB
  0007
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/typeof
hints:
  - 'Guard with `if (typeof id === "string") { ... }` and return the uppercased value inside.'
  - 'After the `if` returns, `id` is a `number`, so use `id.toString().padStart(4, "0")`.'
  - 'Each branch returns, so no `else` is needed.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/typeof && tsc --noEmit format.ts && echo clean
    expect: clean
  - name: Both branches produce the right output
    run: cd /home/learner/lab/narrowing/typeof && node format.ts
    expect: |
      AB
      0007
  - name: It uses a typeof guard
    run: cd /home/learner/lab/narrowing/typeof && grep -Eq 'typeof id.*string' format.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/typeof
  cat > format.ts <<'EOF'
  function format(id: string | number): string {
    if (typeof id === "string") {
      return id.toUpperCase()
    }
    return id.toString().padStart(4, "0")
  }
  console.log(format("ab"))
  console.log(format(7))
  EOF
  tsc --noEmit format.ts && echo clean
  node format.ts
```

```task
id: tn-prove-narrow
title: Read a narrowed type from the error
goal: |
  Still in `~/lab/narrowing/typeof`, write `prove.ts`: a function `f(x: string | number)` with `if (typeof x === "number") { return x.toFixed(1) }` followed by `return x.toFixed(1)` on the line after the `if`. The second call is deliberately wrong: after the `if` handles and returns the number case, `x` is a `string`, which has no `toFixed`.

  Run `tsc --noEmit prove.ts` and confirm that the error names the type `string`, which shows that the compiler narrowed `x` to `string` after the number case returned.
setup: |
  mkdir -p /home/learner/lab/narrowing/typeof
hints:
  - 'The first branch handles the number: `if (typeof x === "number") { return x.toFixed(1) }`.'
  - 'On the line after the `if`, write `return x.toFixed(1)` again: now `x` is a `string`.'
  - 'The error names the narrowed type, so expect `does not exist on type ''string''`.'
checks:
  - name: The error is reported against the narrowed string type
    run: cd /home/learner/lab/narrowing/typeof && tsc --noEmit prove.ts 2>&1 | grep -Eq 'does not exist on type .string.' && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/typeof
  cat > prove.ts <<'EOF'
  function f(x: string | number): string {
    if (typeof x === "number") {
      return x.toFixed(1)
    }
    return x.toFixed(1)
  }
  EOF
  tsc --noEmit prove.ts
```
