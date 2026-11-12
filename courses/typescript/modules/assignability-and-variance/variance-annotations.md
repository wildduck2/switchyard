---
id: variance-annotations
title: Variance annotations
summary: "The compiler already works out, on its own, whether a generic type is covariant or contravariant in each type parameter — you rarely have to say. But you can state it explicitly with `out` (covariant) and `in` (contravariant) in front of a type parameter, which documents your intent and makes the compiler check that your usage matches. This lesson writes a covariant producer and a contravariant consumer with annotations, shows the annotated types assigning as promised, and triggers the `TS2636` you get when an annotation contradicts how the parameter is actually used."
minutes: 23
objectives:
  - "Know that the compiler infers variance automatically, so annotations are optional"
  - "Annotate a covariant parameter with `out` and a contravariant one with `in`"
  - "Use annotations as checked documentation of a type's variance"
  - "Read the `TS2636` error when an annotation conflicts with real usage"
  - "Connect method-syntax parameters to why a wrong annotation can slip through"
sources:
  - title: "TypeScript 4.7 release notes: Optional variance annotations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-7.html#optional-variance-annotations-for-type-parameters
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
resources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
    kind: docs
    note: "The reference for how generic types compare, which is what variance annotations describe. Read it to see the inferred behavior that `in` and `out` make explicit."
  - title: "Wikipedia: Covariance and contravariance (computer science)"
    url: https://en.wikipedia.org/wiki/Covariance_and_contravariance_(computer_science)
    kind: reference
    note: "The vocabulary of `in` and `out` comes from this theory: an `out` position produces values, an `in` position consumes them. Background for why the two annotations point in opposite directions."
---

## The compiler already knows

For a generic type like `Box<T>`, the compiler figures out on its own how `T` affects assignability — whether `Box<Dog>` is assignable to `Box<Animal>` (covariant in `T`), the reverse (contravariant), both (bivariant), or neither (invariant). It does this by looking at **where `T` appears**: a `T` that only comes *out* (as a return type, a readable property) is covariant; a `T` that only goes *in* (as a parameter) is contravariant; one that does both is invariant. You usually never think about it — it just works.

TypeScript 4.7 added a way to **write the variance down** anyway, with `out` and `in`:

- `out T` — `T` is covariant: it is produced, flows outward. `Box<Dog>` is assignable to `Box<Animal>`.
- `in T` — `T` is contravariant: it is consumed, flows inward. `Box<Animal>` is assignable to `Box<Dog>`.

The annotations do not *change* the variance — the compiler would infer the same thing. They do two jobs: they document the intent for a reader, and they make the compiler **check** that the parameter is really used that way, so a later edit that breaks the pattern is caught.

## A producer and a consumer

Write a `Producer` that only returns its `T` (covariant, `out`) and a `Consumer` that only accepts its `T` (contravariant, `in`), then use the covariant one:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/annotations

$ cd ~/lab/assignability-and-variance/annotations

$ cat > variance.ts <<'EOF'
interface Producer<out T> {
  make(): T
}
interface Consumer<in T> {
  take(value: T): void
}

const pDog: Producer<{ name: string; breed: string }> = {
  make: () => ({ name: "Rex", breed: "corgi" }),
}
const pAnimal: Producer<{ name: string }> = pDog
console.log(pAnimal.make().name)
EOF

$ tsc --noEmit variance.ts

$ node variance.ts
Rex
```

The assignment `const pAnimal: Producer<{ name: string }> = pDog` works because `Producer` is covariant in `T`: it only ever *produces* a `T`, so a producer of the more specific `{ name, breed }` is safely a producer of the more general `{ name }` — whatever it makes has a `name`. The `out` annotation says so out loud, and the compiler confirmed the body matches. `Consumer`, marked `in`, would assign the opposite way.

## When the annotation is a lie

The check has teeth. If you mark a parameter `out` but then use it in an *input* position — so it is really contravariant, or invariant — the compiler rejects the annotation with `TS2636`:

```console runnable
$ cat > wrong.ts <<'EOF'
interface Box<out T> {
  get: () => T
  set: (value: T) => void
}
EOF

$ tsc --noEmit wrong.ts
wrong.ts(1,15): error TS2636: Type 'Box<sub-T>' is not assignable to type 'Box<super-T>' as implied by variance annotation.
  Types of property 'set' are incompatible.
    Type '(value: sub-T) => void' is not assignable to type '(value: super-T) => void'.
      Types of parameters 'value' and 'value' are incompatible.
        Type 'super-T' is not assignable to type 'sub-T'.
```

`Box` claims `out T`, but `set: (value: T) => void` feeds a `T` *in*, which makes the type invariant, not covariant. `TS2636` reports the contradiction, using `sub-T` and `super-T` to name a more-specific and more-general `T`: the `out` annotation promises `Box<sub-T>` is assignable to `Box<super-T>`, and the `set` parameter breaks that promise. The fix is to tell the truth — drop the annotation and let the compiler infer invariance, or remove the `set` so the type really is covariant.

Note the exact syntax that triggered it: `set` is written as a **function-valued property** (`set: (value: T) => void`). Had it been a **method** (`set(value: T): void`), its parameter would be checked bivariantly and the `out` annotation would slip through unchallenged — the same method-parameter hole from the last lesson, reappearing here. Function-property syntax is what makes the variance check strict.

```quiz
id: annot-meaning
question: "What does the `out` in `interface Store<out T>` assert?"
options:
  - text: "`T` is covariant — `Store<Dog>` is assignable to `Store<Animal>` — and the compiler checks `T` is only produced, never consumed"
    correct: true
  - "`T` must be an output parameter of every method"
  - "`T` is contravariant, so `Store<Animal>` is assignable to `Store<Dog>`"
  - "`T` is excluded from the emitted JavaScript"
explain: "`out` declares covariance: the type produces `T` values, so a store of a subtype is a store of the supertype. It is checked documentation — if `T` is used in an input position, the compiler reports `TS2636`. `in` would declare the opposite, contravariance."
```

```mistakes
- **Reaching for annotations by default.** The compiler infers variance correctly without them. Add `in`/`out` only to document a public type or to lock in an intended variance, not routinely.
- **Mixing up `in` and `out`.** `out` is covariant (produced, flows out); `in` is contravariant (consumed, flows in). An `out` parameter used as an input is the classic `TS2636`.
- **Annotating a parameter used both ways.** If `T` is both produced and consumed, it is invariant — neither `in` nor `out` fits, and forcing one is an error. Leave it unannotated.
- **Expecting a wrong annotation on a method to be caught.** Method parameters are bivariant, so a bad `out` can pass silently on a method. Use function-property syntax if you want the annotation enforced.
```

## Practice

```task
id: annot-covariant
title: Mark and use a covariant type
goal: |
  Work in `~/lab/assignability-and-variance/annotations`. Write `reader.ts` with `interface Reader<out T> { read: () => T }`. Create a `const detailed: Reader<{ id: number; tag: string }>` whose `read` returns `{ id: 1, tag: "a" }`, assign it to a `const basic: Reader<{ id: number }> = detailed`, and print `basic.read().id`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  1
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/annotations
hints:
  - 'Use function-property syntax `read: () => T` so the type is genuinely covariant.'
  - 'The `out` annotation lets a `Reader` of the richer object stand in for a `Reader` of the smaller one.'
  - 'Print `basic.read().id`.'
checks:
  - name: The covariant annotation type-checks and the assignment is allowed
    run: cd /home/learner/lab/assignability-and-variance/annotations && tsc --noEmit reader.ts && echo clean
    expect: clean
  - name: Running it reads through the narrower type
    run: cd /home/learner/lab/assignability-and-variance/annotations && node reader.ts
    expect: '1'
solution: |
  cd ~/lab/assignability-and-variance/annotations
  cat > reader.ts <<'EOF'
  interface Reader<out T> { read: () => T }
  const detailed: Reader<{ id: number; tag: string }> = {
    read: () => ({ id: 1, tag: "a" }),
  }
  const basic: Reader<{ id: number }> = detailed
  console.log(basic.read().id)
  EOF
  node reader.ts
```

```task
id: annot-conflict
title: Trigger a variance-annotation conflict
goal: |
  Still in `~/lab/assignability-and-variance/annotations`, write `cell.ts` with `interface Cell<out T> { get: () => T; put: (value: T) => void }` — an `out` annotation contradicted by the `put` input. Confirm the compiler rejects the annotation with `TS2636`.

  Run `tsc --noEmit cell.ts` and confirm it reports `TS2636`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/annotations
hints:
  - 'Write both members as function-valued properties, not methods, so the check is enforced.'
  - 'The `put` parameter is an input position, which conflicts with `out`.'
  - 'The error code is `TS2636`.'
checks:
  - name: The contradictory annotation is reported as TS2636
    run: cd /home/learner/lab/assignability-and-variance/annotations && tsc --noEmit cell.ts 2>&1 | grep -q 'TS2636' && echo found
    expect: found
solution: |
  cd ~/lab/assignability-and-variance/annotations
  cat > cell.ts <<'EOF'
  interface Cell<out T> {
    get: () => T
    put: (value: T) => void
  }
  EOF
  tsc --noEmit cell.ts
```
