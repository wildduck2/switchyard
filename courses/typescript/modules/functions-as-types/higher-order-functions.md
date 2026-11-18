---
id: higher-order-functions
title: Higher-order functions
summary: "A higher-order function takes a function as an argument, returns one or does both. It is the shape behind `map`, `filter`, middleware and function factories. This lesson types a function factory and a generic `compose` that carries types through two steps. It also covers the rule that surprises beginners, that a callback may accept fewer parameters than its slot provides but never more, and reads the `TS2345` error when a callback demands arguments its slot will not pass."
minutes: 24
objectives:
  - "Type a function that returns a function, a factory"
  - "Write a generic `compose` that threads types through two functions"
  - "Explain why a callback may take fewer parameters than its slot provides"
  - "Read the `TS2345` error when a callback requires more parameters than are passed"
  - "Recognise higher-order functions as the pattern behind `map`, `filter` and middleware"
sources:
  - title: "TypeScript Handbook: Function Type Expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
  - title: "TypeScript Handbook: Parameter assignability"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html#comparing-two-functions
  - title: "MDN: Higher-order function"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Higher-order_function
resources:
  - title: "MDN: Array.prototype.map()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
    kind: reference
    note: "The standard higher-order function. Its callback type has three parameters, and a callback with one still works, which is the fewer-parameters rule this lesson explains."
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
    kind: docs
    note: "The structural rules for when one function type is assignable to another, including why callback parameter counts compare the way they do. [[assignability-and-variance]] covers them in depth."
---

## A function that returns a function

A *higher-order function* is one that works with functions as data, taking one as an argument, returning one or both. You met the first kind in [[functions]], where a callback is passed to a typed parameter. The other kind returns a function, which is how you build configured behaviour. A factory takes some settings and hands back a function that closes over them:

```console runnable
$ mkdir -p ~/lab/functions-as-types/hof

$ cd ~/lab/functions-as-types/hof

$ cat > factory.ts <<'EOF'
function multiplier(factor: number): (n: number) => number {
  return (n) => n * factor
}
const triple = multiplier(3)
console.log(triple(5))
console.log(multiplier(10)(4))
EOF

$ tsc --declaration --emitDeclarationOnly factory.ts

$ cat factory.d.ts
declare function multiplier(factor: number): (n: number) => number;
declare const triple: (n: number) => number;
```

`multiplier`'s return type is itself a function type, `(n: number) => number`. It returns an arrow that captures `factor` and multiplies by it. The declaration file confirms the chain. `multiplier` returns `(n: number) => number`, and `triple`, the result of `multiplier(3)`, has that type. So `triple(5)` is `15`, and `multiplier(10)(4)` builds a times-ten function and calls it at once for `40`. The returned arrow's parameter `n` needs no annotation, because the declared return type already fixes it.

## A generic composition

Composition, running one function and feeding its result into the next, is the higher-order pattern that most needs generics, because the types have to line up where the two functions meet. `compose(f, g)` returns a function that does `f(g(x))`, so `g`'s output type must be `f`'s input type:

```console runnable
$ cat > compose.ts <<'EOF'
function compose<A, B, C>(f: (b: B) => C, g: (a: A) => B): (a: A) => C {
  return (a) => f(g(a))
}
const double = (n: number) => n * 2
const toLabel = (n: number) => `#${n}`
const doubleThenLabel = compose(toLabel, double)
console.log(doubleThenLabel(10))
EOF

$ tsc --declaration --emitDeclarationOnly compose.ts

$ cat compose.d.ts
declare function compose<A, B, C>(f: (b: B) => C, g: (a: A) => B): (a: A) => C;
declare const double: (n: number) => number;
declare const toLabel: (n: number) => string;
declare const doubleThenLabel: (a: number) => string;
```

Three type parameters name the three types in play. `A` goes into `g`, `B` is `g`'s output and `f`'s input, and `C` is `f`'s output. The return type `(a: A) => C` is the whole pipeline. At the call, `compose(toLabel, double)` infers `A` as `number` from `double`'s input, `B` as `number` from `double`'s output and `toLabel`'s input, and `C` as `string` from `toLabel`'s output, so `doubleThenLabel` is `(a: number) => string`. Calling it with `10` runs `double` to get `20`, then `toLabel` to get `#20`. If `g`'s output did not match `f`'s input, the compiler would infer `B` from one function and reject the other with `TS2345`, so the types guarantee that the pipeline connects.

```quiz
id: hof-compose-types
question: "In `compose<A, B, C>(f: (b: B) => C, g: (a: A) => B): (a: A) => C`, what role does `B` play?"
options:
  - text: "It is the type passed between the two functions, `g`'s return type and `f`'s parameter type, so the compiler checks that the pipeline connects"
    correct: true
  - "It is the final result type, because the composed function returns whatever `B` is"
  - "It is always `unknown`, because a type parameter in the middle of a signature cannot be inferred"
  - "It is the type of `compose` itself, because the middle type parameter names the function being declared"
explain: "`B` is where the two functions meet. `g` produces a `B` and `f` consumes a `B`. Sharing one type parameter there forces `g`'s output and `f`'s input to agree, which is what makes composition type-safe."
```

## A callback may take fewer parameters, never more

This rule surprises many newcomers. When you pass a callback to a higher-order function, the callback may accept fewer parameters than the slot will pass it, and the extra arguments are ignored. That is why `[1, 2, 3].map(n => n + 1)` works even though `map` calls the callback with three arguments, the value, the index and the array:

```console runnable
$ cat > fewer.ts <<'EOF'
function each(xs: number[], fn: (value: number, index: number) => void): void {
  xs.forEach((v, i) => fn(v, i))
}
each([10, 20, 30], (v) => console.log(v))
EOF

$ node fewer.ts
10
20
30
```

`each` declares its callback as `(value: number, index: number) => void`, with two parameters. The callback passed, `(v) => console.log(v)`, takes only one. That is fine. It ignores the index, and the compiler accepts it, because a function that uses fewer arguments than it is given is always safe. Turn it around and demand more parameters than the slot provides, and it is an error, because those extra arguments would be `undefined`:

```console runnable
$ cat > more.ts <<'EOF'
type Handler = (value: number) => void
function each(xs: number[], fn: Handler): void {
  xs.forEach((v) => fn(v))
}
const needsTwo = (value: number, index: number) => console.log(value, index)
each([1, 2], needsTwo)
EOF

$ tsc --noEmit more.ts
more.ts(6,14): error TS2345: Argument of type '(value: number, index: number) => void' is not assignable to parameter of type 'Handler'.
  Target signature provides too few arguments. Expected 2 or more, but got 1.
```

`Handler` passes its callback one argument. `needsTwo` requires two, so calling it through a `Handler` slot would leave `index` undefined. The compiler rejects it with `TS2345`, and the second line of the message states the rule, "Target signature provides too few arguments. Expected 2 or more, but got 1." A callback must not need more than its slot will hand it. Fewer is safe and more is not. This asymmetry is one case of the broader assignability rules for functions, which [[assignability-and-variance]] covers.

## The pattern is everywhere

Once you see it, the higher-order shape is behind much of the code you write. `map`, `filter` and `reduce` take a callback, and so do `setTimeout`, event listeners and promise `.then`. Express-style middleware receives a `next` function to call, and decorators and the factories above return functions. Typing them is the function-type work of this module, with a function type for the parameter or the return value, a generic to carry types through and the fewer-not-more rule so the callbacks line up.

```mistakes
- **Thinking a callback must match the slot's parameter count exactly.** It may take fewer, and the extra arguments are ignored. `arr.map(n => n)` is fine although `map` passes three. Only requiring more is an error.
- **Annotating a returned function's parameters redundantly.** When the enclosing return type already fixes them, as in `multiplier`, the inner `(n) => ...` needs no annotation on `n`.
- **Breaking the seam in a composition.** In `compose(f, g)`, `g`'s output must be `f`'s input. If they disagree, the call is rejected with `TS2345`. Fix the types instead of casting past the error.
- **Using a cast when a callback is rejected.** A `TS2345` "too few arguments" error means the callback wants data the slot will not pass. Drop the parameter the callback does not get, instead of asserting the mismatch away.
```

## Practice

```task
id: hof-adder-factory
title: A function factory
goal: |
  Work in `~/lab/functions-as-types/hof`. Write `adder.ts` with a function `adder(base: number)` whose return type is `(n: number) => number` and which returns a function adding `base` to its argument. Make an `addTen` with `adder(10)` and print two calls:

  ```
  15
  107
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/hof
hints:
  - 'The return type is a function type: `function adder(base: number): (n: number) => number`.'
  - 'Return `(n) => n + base`.'
  - 'Build `const addTen = adder(10)`, then print `addTen(5)` and `addTen(97)`.'
checks:
  - name: The factory returns a working adder
    run: cd /home/learner/lab/functions-as-types/hof && node adder.ts
    expect: |
      15
      107
  - name: Its return type is a function type
    run: cd /home/learner/lab/functions-as-types/hof && tsc --declaration --emitDeclarationOnly adder.ts && grep -Eq 'adder.*n.*number.*number' adder.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions-as-types/hof
  cat > adder.ts <<'EOF'
  function adder(base: number): (n: number) => number {
    return (n) => n + base
  }
  const addTen = adder(10)
  console.log(addTen(5))
  console.log(addTen(97))
  EOF
  node adder.ts
  tsc --declaration --emitDeclarationOnly adder.ts
```

```task
id: hof-too-many
title: Watch a greedy callback get rejected
goal: |
  Still in `~/lab/functions-as-types/hof`, write `greedy.ts` with a type `Visit = (value: string) => void` and a function `run(xs: string[], fn: Visit)` that does `xs.forEach((v) => fn(v))`. Define a callback `const needsIndex = (value: string, index: number) => console.log(value, index)` and pass it to `run`. Confirm the compiler rejects the callback that wants more parameters than the slot provides.

  Run `tsc --noEmit greedy.ts` and confirm the error is `TS2345`, because the callback expects two arguments and the slot passes one.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/hof
hints:
  - 'The slot passes one argument: `type Visit = (value: string) => void`.'
  - 'The callback demands two: `(value: string, index: number) => ...`.'
  - 'Passing `needsIndex` to `run` is the `TS2345` error.'
checks:
  - name: The callback requiring more parameters is rejected
    run: cd /home/learner/lab/functions-as-types/hof && tsc --noEmit greedy.ts 2>&1 | grep -q 'TS2345' && echo caught
    expect: caught
solution: |
  cd ~/lab/functions-as-types/hof
  cat > greedy.ts <<'EOF'
  type Visit = (value: string) => void
  function run(xs: string[], fn: Visit): void {
    xs.forEach((v) => fn(v))
  }
  const needsIndex = (value: string, index: number) => console.log(value, index)
  run(["a", "b"], needsIndex)
  EOF
  tsc --noEmit greedy.ts
```
