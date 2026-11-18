---
id: variance-of-functions
title: Variance of functions
summary: "When is one function type assignable to another? The return type and the parameter types follow opposite rules. A function may return a more specific type than required, because return types are covariant. It must accept every argument that the target accepts, because parameter types are contravariant, and a function that stands in for another has to handle every argument that a caller might pass. This lesson shows both directions with real output. It also shows how `strictFunctionTypes` makes the parameter check sound and why the option leaves methods out."
minutes: 26
objectives:
  - "Explain why return types are covariant, so that a function may return a subtype of the required type"
  - "Explain why parameter types are contravariant, so that a function must accept the required type or a supertype of it"
  - "Predict which of two function assignments is safe and which is not"
  - "Describe what `strictFunctionTypes` checks and why it leaves methods out"
  - "Read the `TS2322` that reports incompatible parameter types"
sources:
  - title: "TypeScript Handbook: Type Compatibility (Function Parameter Bivariance)"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html#function-parameter-bivariance
  - title: "TypeScript 2.6 release notes: strictFunctionTypes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-6.html
resources:
  - title: "tsconfig reference: strictFunctionTypes"
    url: https://www.typescriptlang.org/tsconfig/#strictFunctionTypes
    kind: reference
    note: "The reference entry for the option that checks the parameters of function types contravariantly. The option is part of `strict`, and the page states what it covers and that it leaves method parameters out."
  - title: "Wikipedia: Covariance and contravariance (computer science)"
    url: https://en.wikipedia.org/wiki/Covariance_and_contravariance_(computer_science)
    kind: docs
    note: "The general theory behind the two directions. It explains why a function that stands in for another may return a narrower type and must accept a wider one, and it is background reading for the terms covariant and contravariant."
---

## Two directions in one type

A function type has parameters that go in and a return type that comes out, and assignability treats the two ends differently. The question is always whether a function can safely stand in for the one that the target type describes. A stand-in is called with the target's arguments, and its result is used as the target's result. That gives two rules:

- It may return a more specific type than required. A caller that expects an `Animal` and gets a `Dog` is fine, because a `Dog` is an `Animal`. Return types are *covariant*, which means that they vary in the same direction as the whole function type.
- It must accept every argument that the target accepts. A caller of the target may pass any `Animal`, so a stand-in that requires a `Dog` would receive animals that it cannot handle. Parameter types are *contravariant*, which means that they vary in the opposite direction.

The next two sections show each rule with real compiler output.

## Return types are covariant

A function that returns a `Dog` is assignable to a function type that returns an `Animal`, because every `Dog` is an `Animal`:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/variance

$ cd ~/lab/assignability-and-variance/variance

$ cat > ret.ts <<'EOF'
type Animal = { name: string }
type Dog = { name: string; breed: string }

let makeAnimal: () => Animal
const makeDog: () => Dog = () => ({ name: "Rex", breed: "corgi" })

makeAnimal = makeDog
console.log(makeAnimal().name)
EOF

$ tsc --noEmit ret.ts

$ node ret.ts
Rex
```

`tsc` accepts `makeAnimal = makeDog`. A caller of `makeAnimal` expects an `Animal`, and `makeDog` returns a `Dog`, which has every member of an `Animal` and one more. The result is safe to use as an `Animal`, and the program prints `Rex`. That is covariance. The return type may be a subtype of the promised type.

## Parameter types are contravariant

For parameters, the safe direction is reversed. A function is a safe stand-in only if it accepts every argument that the target might be called with. So a function that accepts any `Animal` can stand in for one that accepts a `Dog`, but not the reverse:

```console runnable
$ cat > param.ts <<'EOF'
type Animal = { name: string }
type Dog = { name: string; breed: string }

let handleDog: (d: Dog) => void = (d) => console.log(d.breed)
const handleAnimal: (a: Animal) => void = (a) => console.log(a.name)

handleDog = handleAnimal
handleDog({ name: "Rex", breed: "corgi" })
EOF

$ tsc --noEmit param.ts

$ node param.ts
Rex
```

`handleDog = handleAnimal` is safe and compiles. Callers pass a `Dog` to `handleDog`. `handleAnimal` accepts any `Animal`, and every `Dog` is an `Animal`, so it handles every call. The program prints `Rex`, because `handleDog` now holds `handleAnimal`, which prints the name. Now reverse the assignment, and assign the `Dog` handler to the `Animal` variable:

```console runnable
$ cat > param-bad.ts <<'EOF'
type Animal = { name: string }
type Dog = { name: string; breed: string }

let handleDog: (d: Dog) => void = (d) => console.log(d.breed)
let handleAnimal: (a: Animal) => void = (a) => console.log(a.name)

handleAnimal = handleDog
EOF

$ tsc --noEmit param-bad.ts
param-bad.ts(7,1): error TS2322: Type '(d: Dog) => void' is not assignable to type '(a: Animal) => void'.
  Types of parameters 'd' and 'a' are incompatible.
    Property 'breed' is missing in type 'Animal' but required in type 'Dog'.
```

The error has three lines. The first line names the two function types. The second line says that the parameters `d` and `a` are incompatible, and the third line gives the reason, which is that an `Animal` has no `breed`. The position `(7,1)` points at `handleAnimal`, at the start of the assignment. `handleAnimal` can be called with any `Animal`, but `handleDog` reads `d.breed`. If the compiler allowed the assignment, `handleDog` could receive an `Animal` without a `breed` and print `undefined`. That is contravariance. The parameter type of a stand-in may be a supertype of the required type, never a subtype.

```quiz
id: variance-direction
question: "`Dog` is a subtype of `Animal`. Which function assignment is safe?"
options:
  - text: "`(a: Animal) => void` assigned to a `(d: Dog) => void` variable, because a function that takes any `Animal` handles every `Dog`"
    correct: true
  - "`(d: Dog) => void` assigned to a `(a: Animal) => void` variable, because `Dog` is the more specific type"
  - "Both directions, because `Dog` and `Animal` share the `name` member"
  - "Neither direction, because the two parameter types differ"
explain: "Parameters are contravariant, so a function may accept a more general type than required. A function that takes an `Animal` handles every `Dog`, so it fits a variable of type `(d: Dog) => void`. In the reverse direction, a function that takes a `Dog` would receive animals that it cannot handle."
```

## strictFunctionTypes and the method exception

The option `strictFunctionTypes` turns on the parameter rule above. It is part of `strict`, which the `tsc` in this course turns on by default. With the option off, the compiler goes back to an older rule, where parameters are *bivariant*. A parameter type then fits when it is assignable to the target's parameter type in either direction:

```console runnable
$ tsc --noEmit --strictFunctionTypes false param-bad.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo "exit $?"` prints its exit status, `0`. So the unsafe assignment compiles with the option off. Before TypeScript 2.6, this was the only rule, and the option keeps it available for old code. Leave `strictFunctionTypes` on, because it catches real bugs.

Method parameters keep the bivariant rule even with the option on. A member declared with method syntax, such as `handle(a: Animal): void`, is checked bivariantly. The same member declared as a property with a function type, such as `handle: (a: Animal) => void`, is checked contravariantly. Here is one object assigned to both kinds of interface:

```console runnable
$ cat > methods.ts <<'EOF'
type Animal = { name: string }
type Dog = { name: string; breed: string }

interface MethodStyle {
  handle(a: Animal): void
}
interface PropertyStyle {
  handle: (a: Animal) => void
}

const dogOnly = { handle: (d: Dog) => console.log(d.breed) }
const m: MethodStyle = dogOnly
const p: PropertyStyle = dogOnly
EOF

$ tsc --noEmit methods.ts
methods.ts(13,7): error TS2322: Type '{ handle: (d: Dog) => void; }' is not assignable to type 'PropertyStyle'.
  Types of property 'handle' are incompatible.
    Type '(d: Dog) => void' is not assignable to type '(a: Animal) => void'.
      Types of parameters 'd' and 'a' are incompatible.
        Property 'breed' is missing in type 'Animal' but required in type 'Dog'.
```

Only line 13 fails, at `p`. `MethodStyle` declares `handle` as a method, so the compiler accepts a `handle` that only takes a `Dog`. `PropertyStyle` declares the same member as a property, so the compiler applies the contravariant rule. The error works its way in, one line at a time, from the object to the property `handle`, then to the two function types, then to the parameters and the missing `breed`. TypeScript keeps methods bivariant on purpose, so that a `Dog[]` stays assignable to an `Animal[]`, because array methods such as `push` take the element type as a parameter. The last lesson in this module, the-soundness-gaps, lists this gap with the others. If you want the strict check for a member, declare it as a property.

```mistakes
- **Getting the parameter direction backwards.** Parameters are contravariant, so a stand-in may accept more general inputs, not more specific ones. The function that takes an `Animal` is the one that fits in more places.
- **Assuming that return types and parameter types vary the same way.** Return types are covariant, so a more specific return type is allowed. Parameter types are contravariant, so a stand-in must accept at least the required type. The two rules point in opposite directions.
- **Thinking that method syntax and property syntax are interchangeable.** `handle(x: T): void` is checked bivariantly, and `handle: (x: T) => void` is checked contravariantly under `strictFunctionTypes`. The syntax changes the check.
- **Turning off `strictFunctionTypes` to silence an error.** The error is usually right. Turning the option off brings back the unsound rule for the whole program.
```

## Practice

```task
id: variance-return
title: Return a subtype through a wider function type
goal: |
  Work in `~/lab/assignability-and-variance/variance`. Write `cov.ts` with a type `Shape = { sides: number }`, a type `Square = { sides: number; equal: true }`, a variable `let getShape: () => Shape` and a constant `getSquare: () => Square` that returns `{ sides: 4, equal: true }`. Assign `getShape = getSquare`, and print `getShape().sides`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  4
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/variance
hints:
  - 'A function that returns the more specific `Square` fits a variable whose function type returns `Shape`, because return types are covariant.'
  - 'The extra member `equal: true` makes `Square` more specific than `Shape`.'
  - 'Print `getShape().sides` after the assignment.'
checks:
  - name: The covariant return assignment type-checks
    run: cd /home/learner/lab/assignability-and-variance/variance && tsc --noEmit cov.ts && echo clean
    expect: clean
  - name: Running it prints the value through the wider type
    run: cd /home/learner/lab/assignability-and-variance/variance && node cov.ts
    expect: '4'
solution: |
  cd ~/lab/assignability-and-variance/variance
  cat > cov.ts <<'EOF'
  type Shape = { sides: number }
  type Square = { sides: number; equal: true }
  let getShape: () => Shape
  const getSquare: () => Square = () => ({ sides: 4, equal: true })
  getShape = getSquare
  console.log(getShape().sides)
  EOF
  node cov.ts
```

```task
id: variance-param-bad
title: Catch an unsound parameter assignment
goal: |
  Still in `~/lab/assignability-and-variance/variance`, write `contra.ts` with a type `Animal = { name: string }`, a type `Cat = { name: string; lives: number }` and two variables, `let onAnimal: (a: Animal) => void` and `let onCat: (c: Cat) => void`, each with an arrow function. Then assign `onAnimal = onCat`, which is the unsafe direction. Run `tsc --noEmit --strictFunctionTypes contra.ts`, and confirm that the compiler rejects the assignment with `TS2322`.

  The check runs `tsc --noEmit --strictFunctionTypes contra.ts`, and its output must mention `TS2322`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/variance
hints:
  - 'The unsafe direction assigns the `Cat` handler to the `Animal` variable.'
  - 'The check passes `--strictFunctionTypes`, which turns on the contravariant rule.'
  - 'The error says that the parameters `c` and `a` are incompatible.'
checks:
  - name: The unsafe parameter assignment is rejected as TS2322
    run: cd /home/learner/lab/assignability-and-variance/variance && tsc --noEmit --strictFunctionTypes contra.ts 2>&1 | grep -q 'TS2322' && echo found
    expect: found
solution: |
  cd ~/lab/assignability-and-variance/variance
  cat > contra.ts <<'EOF'
  type Animal = { name: string }
  type Cat = { name: string; lives: number }
  let onAnimal: (a: Animal) => void = (a) => console.log(a.name)
  let onCat: (c: Cat) => void = (c) => console.log(c.lives)
  onAnimal = onCat
  EOF
  tsc --noEmit --strictFunctionTypes contra.ts
```
