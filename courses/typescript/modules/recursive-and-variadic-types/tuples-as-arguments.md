---
id: tuples-as-arguments
title: "Tuples as arguments"
summary: "A function's whole parameter list is a tuple type, so a generic helper can capture it as `Args extends readonly unknown[]`, take a matching tuple of values, and spread it into the call — this is how a type-safe `apply` works, where the argument tuple is checked position by position against the function's parameters. This lesson builds that `apply`, runs it, and watches the compiler reject an argument tuple whose element has the wrong type."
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
    note: "`Args extends readonly unknown[]` is a generic constraint. This is the reference for the `extends` constraint syntax the helper depends on."
  - title: "MDN: Function.prototype.apply()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Function/apply
    kind: reference
    note: "The runtime `apply` that calls a function with an array of arguments. The lesson's typed `apply` is the same idea with the argument array checked at compile time."
---

## A parameter list is a tuple

Every function's parameter list is, to the type system, a tuple. The parameters of `(width: number, height: number) => number` are the tuple `[width: number, height: number]`. That means a generic function can capture *another* function's parameters as a tuple type parameter, accept a matching tuple of actual values, and spread that tuple into the call. This is a type-safe `apply`:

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

Read the signature. `Args` is constrained to a tuple, and `R` is the return type. The first parameter `fn` is any function from `Args` to `R`; the second, `args`, is a tuple of exactly that `Args`. When you call `apply(area, [4, 5])`, the compiler infers `Args = [number, number]` from `area`'s parameters and `R = number` from its return type — then it checks `[4, 5]` against `Args`. Everything lines up, so the call type-checks and `fn(...args)` spreads the tuple back into a normal call. The result is `20`. The built-in `Parameters<T>` utility, covered in [[utility-types]], extracts this same parameter tuple from a function type for you.

## The tuple is checked against the parameters

The point of typing `args` as `Args` is that the argument tuple is validated element by element against the function's parameters. Give `apply` a tuple whose element is the wrong type and the compiler stops you:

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

`area` wants two numbers. The tuple `[4, "five"]` has a string in the second slot, so the second element fails the check against the second parameter: `Type 'string' is not assignable to type 'number'`. The argument tuple is not treated as a loose array — it is matched position by position against the parameter list, exactly as a direct call would be. You get the safety of a normal call while passing the arguments as data.

```quiz
id: taa-apply-infer
question: "In `apply(area, [4, 5])` with `apply<Args extends readonly unknown[], R>(fn: (...args: Args) => R, args: Args): R`, what are `Args` and `R` inferred as?"
options:
  - text: "`Args = [number, number]` and `R = number`, both read from `area`'s signature"
    correct: true
  - "`Args = unknown[]` and `R = unknown`"
  - "`Args = number` and `R = number`"
  - "`Args = [4, 5]` and `R = 20`"
explain: "`Args` is inferred from `area`'s parameter list `[number, number]` and `R` from its return type `number`. The tuple `[4, 5]` is then checked against `Args`. The inference comes from the function's type, not from the literal values."
```

```quiz
id: taa-why-tuple
question: "Why type the second parameter as `args: Args` rather than `args: unknown[]`?"
options:
  - text: "So the argument tuple is checked position by position against the function's parameters"
    correct: true
  - "Because `unknown[]` cannot be spread"
  - "To make the function run faster at runtime"
  - "Because a function cannot take an array parameter"
explain: "Binding `args` to the same `Args` that types `fn`'s parameters ties the two together: the tuple of values must match the parameter list element by element. `unknown[]` would accept any array and lose that per-position checking."
```

```mistakes
- **Typing the arguments as `any[]` or `unknown[]`.** That compiles but throws away the checking — a wrong-typed or wrong-length tuple slips through. Tie the argument tuple to the function with a shared `Args` type parameter.
- **Forgetting the `extends readonly unknown[]` constraint.** Without it, `Args` is not known to be a tuple, so `(...args: Args)` and `args: Args` are errors. Constrain `Args` to a tuple type.
- **Expecting `apply(fn, args)` to allow extra or missing elements.** The tuple's length is part of its type, so a two-parameter function needs a two-element tuple. Pass exactly the arguments the function declares.
- **Confusing this with `Function.prototype.apply`'s `this` argument.** The runtime `fn.apply(thisArg, args)` takes a receiver first; this typed helper is the plain "call with an argument tuple" idea and takes no `this`. Keep them separate.
```

## Practice

```task
id: taa-callwith
title: Build a type-safe callWith
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `callwith.ts` with a generic function `callWith<Args extends readonly unknown[], R>(fn: (...args: Args) => R, args: Args): R` that returns `fn(...args)`. Define `const add = (a: number, b: number, c: number): number => a + b + c`, then call `callWith(add, [1, 2, 3])` and print:

  ```
  6
  ```

  The argument tuple `[1, 2, 3]` is checked against `add`'s three number parameters.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The signature mirrors `apply`: `fn: (...args: Args) => R` and `args: Args`, returning `R`.'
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
  Still in `~/lab/recursive-and-variadic-types`, write `callreturn.ts` with the same `callWith<Args extends readonly unknown[], R>(fn: (...args: Args) => R, args: Args): R`. Define `const repeat = (s: string, n: number): string => s.repeat(n)`, call `callWith(repeat, ["ab", 3])`, and print:

  ```
  ababab
  ```

  `R` is inferred as `string` from `repeat`'s return type, so the result of `callWith` is a `string` — the return type flows through the helper.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Reuse the exact `callWith` signature from the previous task.'
  - '`repeat` returns a `string`, so `R` is inferred as `string`.'
  - 'The argument tuple is `["ab", 3]` — a string then a number, matching `repeat`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit callreturn.ts && echo clean
    expect: clean
  - name: It uses the string method on the result path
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
