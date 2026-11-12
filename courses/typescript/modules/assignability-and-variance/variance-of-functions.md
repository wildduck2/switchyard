---
id: variance-of-functions
title: Variance of functions
summary: "When is one function type assignable to another? The answer depends on the direction of each piece: a function may return a more specific type than required (return types are covariant), but it must accept a more general parameter than required (parameter types are contravariant), because a stand-in function has to cope with every argument the caller might pass. This lesson demonstrates both directions with real output, and shows how `strictFunctionTypes` turns the parameter rule from a loose, unsound check into the sound one — and the single exception, methods, that it deliberately leaves loose."
minutes: 26
objectives:
  - "Explain covariance of return types: a function may return a subtype of what is required"
  - "Explain contravariance of parameters: a function must accept a supertype of what is required"
  - "Predict which of two function assignments is safe and which is not"
  - "Describe what `strictFunctionTypes` checks and why it is off for methods"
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
    note: "The compiler option that makes function-type parameters checked contravariantly. The flag is part of `strict`; this page states exactly what it covers and that method parameters are excluded."
  - title: "Wikipedia: Covariance and contravariance (computer science)"
    url: https://en.wikipedia.org/wiki/Covariance_and_contravariance_(computer_science)
    kind: docs
    note: "The general theory behind the direction rules — why a substitutable function narrows its results and widens its inputs. Background reading for the vocabulary (covariant, contravariant) this lesson uses."
---

## Two directions in one type

A function type has parameters going in and a return type coming out, and assignability treats the two ends differently. The guiding question is always: *can this function safely stand in for the one the target expects?* A stand-in is called with the target's arguments and its result is used as the target's result, so:

- It may **return something more specific** than required — the caller expected an `Animal` and gets a `Dog`, which is an `Animal`, so no promise is broken. Return types are **covariant**: they vary the same way as the whole function.
- It must **accept something more general** than required — the caller might pass any `Animal`, so a stand-in that demands a `Dog` would be handed `Animal`s it cannot handle. Parameter types are **contravariant**: they vary the opposite way.

These two words — covariant and contravariant — name the whole lesson. Take them one at a time.

## Return types are covariant

A function that returns a `Dog` is assignable to a function type that returns an `Animal`, because every `Dog` already is an `Animal`:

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

`makeAnimal = makeDog` is accepted. Anyone calling `makeAnimal` expects an `Animal` back, and `makeDog` hands them a `Dog`, which has everything an `Animal` has (and more). The result is safe to use as an `Animal`. That is covariance: the return type is allowed to be a *subtype* of what was promised.

## Parameter types are contravariant

Now the inputs, where the safe direction flips. A function is a safe stand-in only if it accepts **at least** every argument the target might be called with. So a function that accepts a general `Animal` can stand in for one that accepts a specific `Dog` — but not the reverse:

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

`handleDog = handleAnimal` is safe and compiles. `handleDog` will be called with `Dog`s; `handleAnimal` accepts any `Animal`, and every `Dog` is an `Animal`, so it copes with every call. Now turn it around — assign the `Dog`-handler into the `Animal`-slot:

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

`TS2322` spells out the danger: `handleAnimal` can be called with any `Animal`, but `handleDog` reads `d.breed`, which a bare `Animal` does not have. Letting the assignment through would mean `handleDog` receiving an `Animal` with no `breed` — a crash waiting to happen. The compiler blocks it. That is contravariance: the parameter is allowed to be a *supertype* of what was required, never a subtype.

```quiz
id: variance-direction
question: "`Dog` is a subtype of `Animal`. Which function assignment is safe?"
options:
  - text: "`(a: Animal) => void` assigned to a `(d: Dog) => void` slot"
    correct: true
  - "`(d: Dog) => void` assigned to a `(a: Animal) => void` slot"
  - "Both directions are safe"
  - "Neither direction is safe"
explain: "Parameters are contravariant: a function may accept a *more general* type than required. A function taking `Animal` handles every `Dog`, so it fits a `Dog`-taking slot. The reverse — a `Dog`-taker in an `Animal`-slot — would be handed `Animal`s it cannot handle."
```

## strictFunctionTypes, and the method exception

The sound parameter rule above is switched on by **`strictFunctionTypes`**, which is part of `strict` and on by default in this course's toolchain. Turn it off and the compiler reverts to the older, deliberately unsound behavior where parameters are **bivariant** — assignable in *either* direction:

```console runnable
$ tsc --noEmit --strictFunctionTypes false param-bad.ts

$ echo "exit $?"
exit 0
```

With the check off, the unsafe assignment compiles — that was the pre-2.6 default, kept for backward compatibility. Leave `strictFunctionTypes` on; it catches real bugs.

There is one place the rule stays bivariant even with the flag on: **method** parameters. A member written in method syntax (`handle(d: Dog): void`) is checked bivariantly, while the same member written as a function-valued property (`handle: (d: Dog) => void`) is checked contravariantly. This is a deliberate hole, made so that `Array<Dog>` stays assignable to `Array<Animal>` (its `push` is a method). It is one of the soundness gaps this module's last lesson collects — for now, just know that method syntax opts a parameter out of the strict check.

```mistakes
- **Getting the parameter direction backwards.** Parameters are contravariant: a stand-in accepts *more general* inputs, not more specific. The function that takes `Animal` is the flexible one.
- **Assuming returns and parameters vary the same way.** Returns are covariant (more specific is fine), parameters are contravariant (more general is required). They point in opposite directions.
- **Thinking method and function-property syntax are interchangeable.** `handle(x: T): void` is bivariant; `handle: (x: T) => void` is contravariant under `strictFunctionTypes`. The syntax changes the check.
- **Turning off `strictFunctionTypes` to silence an error.** The error is usually right. Disabling it restores an unsound rule across the whole program.
```

## Practice

```task
id: variance-return
title: Return a subtype through a wider function type
goal: |
  Work in `~/lab/assignability-and-variance/variance`. Write `cov.ts` with `type Shape = { sides: number }` and `type Square = { sides: number; equal: true }`. Declare `let getShape: () => Shape`, a `const getSquare: () => Square` that returns `{ sides: 4, equal: true }`, assign `getShape = getSquare`, and print `getShape().sides`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  4
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/variance
hints:
  - 'A function returning the more specific `Square` fits a slot that returns `Shape` — return types are covariant.'
  - 'Give `Square` the extra member `equal: true` so it is a strict subtype.'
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
  Still in `~/lab/assignability-and-variance/variance`, write `contra.ts` with `type Animal = { name: string }` and `type Cat = { name: string; lives: number }`. Declare `let onAnimal: (a: Animal) => void` and `let onCat: (c: Cat) => void`, each with a body, then assign `onAnimal = onCat` — the unsafe direction. Confirm the compiler rejects it with `TS2322` under the strict function-type check.

  Run the check command below; it must report `TS2322`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/variance
hints:
  - 'The unsafe direction puts the `Cat`-handler into the `Animal`-slot.'
  - 'The check command passes `--strictFunctionTypes` so the contravariant rule is enforced.'
  - 'The error names the parameters `a` and `c` as incompatible.'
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
