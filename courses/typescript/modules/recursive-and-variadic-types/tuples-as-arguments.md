---
id: tuples-as-arguments
title: "Tuples as arguments"
summary: "A function's whole parameter list is a tuple type, so a generic helper can capture it as `Args extends readonly unknown[]`, take a matching tuple of values and spread it into the call. A type-safe `apply` works this way, and it checks the argument tuple position by position against the function's parameters. This lesson builds that `apply`, runs it and watches the compiler reject an argument tuple whose element has the wrong type."
minutes: 24
objectives:
  - "See that a function's parameter list is a tuple type"
  - "Capture a function's parameters as a generic `Args extends readonly unknown[]`"
  - "Write a type-safe `apply(fn, args)` that spreads a tuple into a call"
  - "Watch the argument tuple get checked element by element against the parameters"
  - "Read the error when an argument tuple does not match the function"
sources:
  - title: "TypeScript 4.0 release notes: Variadic Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#variadic-tuple-types
  - title: "TypeScript Handbook: More on Functions - Rest Parameters and Spread"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#rest-parameters-and-arguments
resources:
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
    kind: docs
    note: "The reference for generic constraints such as `Args extends readonly unknown[]`, which the helper depends on."
  - title: "MDN: Function.prototype.apply()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/apply
    kind: reference
    note: "The runtime `apply` that calls a function with an array of arguments. The lesson's typed `apply` follows the same idea and checks the argument array at compile time."
---

## A parameter list is a tuple

To the type system, every function's parameter list is a tuple. The parameters of `(width: number, height: number) => number` are the tuple `[width: number, height: number]`, with the parameter names as labels. So a generic function can capture another function's parameters as a tuple type parameter, accept a matching tuple of values and spread that tuple into the call. This is a type-safe `apply`:

```console runnable
$ mkdir -p ~/lab/recursive-and-variadic-types

$ cd ~/lab/recursive-and-variadic-types

$ cat > apply.ts <<'EOF'
function apply<Args extends readonly unknown[], R>(
  fn: (...args: Args) => R,
  args: Args,
): R {
  return fn(...args)
}

const area = (width: number, height: number): number => width * height

console.log(apply(area, [4, 5]))
EOF

$ tsc --noEmit apply.ts

$ node apply.ts
20
```

Read the signature. `Args` is constrained to an array type, which lets it hold a tuple, and `R` is the return type. The first parameter, `fn`, is any function from `Args` to `R`, and the second, `args`, is a tuple of exactly that `Args`. When you call `apply(area, [4, 5])`, the compiler infers `Args` from `area`'s parameters as `[width: number, height: number]`, the same type as `[number, number]`, and `R` as `number` from its return type. Then it checks `[4, 5]` against `Args`. Everything matches, so the call type-checks, and `fn(...args)` spreads the tuple back into a normal call. The result is `20`. [[utility-types]] covers the built-in `Parameters<T>`, which extracts the same parameter tuple from a function type.

## The tuple is checked against the parameters

Typing `args` as `Args` makes the compiler check the argument tuple element by element against the function's parameters. Give `apply` a tuple with an element of the wrong type, and the compiler stops you:

```console runnable
$ cat > apply-bad.ts <<'EOF'
function apply<Args extends readonly unknown[], R>(
  fn: (...args: Args) => R,
  args: Args,
): R {
  return fn(...args)
}

const area = (width: number, height: number): number => width * height

console.log(apply(area, [4, "five"]))
EOF

$ tsc --noEmit apply-bad.ts
apply-bad.ts(10,29): error TS2322: Type 'string' is not assignable to type 'number'.
```

`area` takes two numbers. The tuple `[4, "five"]` has a string in the second position, so the second element fails the check against the second parameter with `Type 'string' is not assignable to type 'number'`. The position `(10,29)` points at `"five"` itself. The compiler does not treat the argument tuple as a loose array. It matches the tuple position by position against the parameter list, as it would check a direct call. You get the safety of a normal call while passing the arguments as data.

```quiz
id: taa-apply-infer
question: "In `apply(area, [4, 5])` with `apply<Args extends readonly unknown[], R>(fn: (...args: Args) => R, args: Args): R`, what are `Args` and `R` inferred as?"
options:
  - text: "`Args = [number, number]` and `R = number`, both read from `area`'s signature"
    correct: true
  - "`Args = unknown[]` and `R = unknown`, because inference falls back to the constraints"
  - "`Args = number` and `R = number`, because both come from the parameter types"
  - "`Args = [4, 5]` and `R = 20`, because inference reads the literal values"
explain: "`Args` is inferred from `area`'s parameter list `[number, number]` and `R` from its return type `number`. The tuple `[4, 5]` is then checked against `Args`. The inference comes from the function's type, not from the literal values."
```

```quiz
id: taa-why-tuple
question: "Why type the second parameter as `args: Args` instead of `args: unknown[]`?"
options:
  - text: "So the argument tuple is checked position by position against the function's parameters"
    correct: true
  - "Because `unknown[]` cannot be spread"
  - "To make the function run faster at runtime"
  - "Because a function cannot take an array parameter"
explain: "Typing `args` with the same `Args` that types `fn`'s parameters ties the two together, so the tuple of values must match the parameter list element by element. `unknown[]` would accept any array and lose that checking by position."
```

```mistakes
- **Typing the arguments as `any[]` or `unknown[]`.** That compiles but loses the checking, so a tuple with the wrong types or the wrong length gets through. Tie the argument tuple to the function with a shared `Args` type parameter.
- **Forgetting the `extends readonly unknown[]` constraint.** Without it, the compiler does not know that `Args` is an array, so `(...args: Args)` fails with `TS2370: A rest parameter must be of an array type`, and spreading `args` into the call fails too. Constrain `Args` to an array type.
- **Expecting `apply(fn, args)` to allow extra or missing elements.** The tuple's length is part of its type, so a function with two parameters needs a two-element tuple. `apply(area, [4, 5, 6])` fails with `Source has 3 element(s) but target allows only 2`.
- **Confusing this helper with `Function.prototype.apply`.** The runtime `fn.apply(thisArg, args)` takes a receiver first. This typed helper only calls a function with an argument tuple and takes no `this`.
```

## Practice

```task
id: taa-callwith
title: Build a type-safe callWith
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `callwith.ts` with a generic function `callWith<Args extends readonly unknown[], R>(fn: (...args: Args) => R, args: Args): R` that returns `fn(...args)`. Define `const add = (a: number, b: number, c: number): number => a + b + c`, call `callWith(add, [1, 2, 3])` and print the result:

  ```
  6
  ```

  The argument tuple `[1, 2, 3]` is checked against `add`'s three number parameters.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The signature is the same as for `apply`, with `fn: (...args: Args) => R` and `args: Args`, returning `R`.'
  - 'The body is `return fn(...args)`.'
  - 'Call `callWith(add, [1, 2, 3])` and print the result.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit callwith.ts && echo clean
    expect: clean
  - name: It spreads the argument tuple into the call
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q 'fn(\.\.\.args)' callwith.ts && echo ok
    expect: ok
  - name: It prints the sum
    run: cd /home/learner/lab/recursive-and-variadic-types && node callwith.ts
    expect: '6'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > callwith.ts <<'EOF'
  function callWith<Args extends readonly unknown[], R>(
    fn: (...args: Args) => R,
    args: Args,
  ): R {
    return fn(...args)
  }

  const add = (a: number, b: number, c: number): number => a + b + c

  console.log(callWith(add, [1, 2, 3]))
  EOF
  tsc --noEmit callwith.ts
  node callwith.ts
```

```task
id: taa-return-flows
title: Watch the return type flow through
goal: |
  Still in `~/lab/recursive-and-variadic-types`, write `callreturn.ts` with the same `callWith<Args extends readonly unknown[], R>(fn: (...args: Args) => R, args: Args): R`. Define `const repeat = (s: string, n: number): string => s.repeat(n)`, call `callWith(repeat, ["ab", 3])` and print the result:

  ```
  ababab
  ```

  `R` is inferred as `string` from `repeat`'s return type, so the result of `callWith` is a `string`. The return type passes through the helper unchanged.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Reuse the exact `callWith` signature from the previous task.'
  - '`repeat` returns a `string`, so `R` is inferred as `string`.'
  - 'The argument tuple is `["ab", 3]`, a string and then a number, which matches `repeat`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit callreturn.ts && echo clean
    expect: clean
  - name: It calls the string method repeat
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q 's.repeat(n)' callreturn.ts && echo ok
    expect: ok
  - name: It prints the repeated string
    run: cd /home/learner/lab/recursive-and-variadic-types && node callreturn.ts
    expect: 'ababab'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > callreturn.ts <<'EOF'
  function callWith<Args extends readonly unknown[], R>(
    fn: (...args: Args) => R,
    args: Args,
  ): R {
    return fn(...args)
  }

  const repeat = (s: string, n: number): string => s.repeat(n)

  console.log(callWith(repeat, ["ab", 3]))
  EOF
  tsc --noEmit callreturn.ts
  node callreturn.ts
```
