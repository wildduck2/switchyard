---
id: variance-annotations
title: Variance annotations
summary: "The compiler works out on its own whether a generic type is covariant or contravariant in each type parameter, so you rarely have to say it. You can still state it, with `out` for covariant or `in` for contravariant in front of a type parameter. The annotation documents your intent, and the compiler checks that the type uses the parameter that way. This lesson annotates a covariant producer and a contravariant consumer, assigns each one in its allowed direction and triggers the `TS2636` error for an annotation that contradicts how the type uses its parameter."
minutes: 23
objectives:
  - "Know that the compiler infers variance, so annotations are optional"
  - "Annotate a covariant parameter with `out` and a contravariant one with `in`"
  - "Use annotations as checked documentation of a type's variance"
  - "Read the `TS2636` error for an annotation that conflicts with how the type uses its parameter"
  - "Explain why a wrong annotation passes the check when the member is a method"
sources:
  - title: "TypeScript 4.7 release notes: Optional variance annotations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-7.html#optional-variance-annotations-for-type-parameters
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
resources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
    kind: docs
    note: "The handbook page on how types compare, including generic types, whose variance the annotations describe. It shows the inferred behavior that `in` and `out` state explicitly."
  - title: "Wikipedia: Covariance and contravariance (computer science)"
    url: https://en.wikipedia.org/wiki/Covariance_and_contravariance_(computer_science)
    kind: reference
    note: "The theory behind the names `in` and `out`. A type parameter in an output position is produced, and one in an input position is consumed, which is why the two annotations point in opposite directions."
---

## The compiler already knows

For a generic type such as `Box<T>`, the compiler works out on its own how `T` affects assignability. There are four cases:

- *Covariant* in `T`, when `Box<Dog>` is assignable to `Box<Animal>`.
- *Contravariant*, when `Box<Animal>` is assignable to `Box<Dog>`.
- *Bivariant*, when both directions are allowed.
- *Invariant*, when neither direction is allowed.

The compiler decides by looking at where `T` appears. A `T` that only comes out, such as a return type or a property, makes the type covariant. A `T` that only goes in, such as the parameter of a function type, makes it contravariant. A `T` in both kinds of position makes it invariant. Most of the time, you never need to think about it.

TypeScript 4.7 added a way to write the variance down, with `out` and `in`:

- `out T` says that `T` is covariant. The type produces values of `T`, and `Box<Dog>` is assignable to `Box<Animal>`.
- `in T` says that `T` is contravariant. The type consumes values of `T`, and `Box<Animal>` is assignable to `Box<Dog>`.

An annotation that matches how the type uses `T` states the variance that the compiler would infer anyway, so it does not change which assignments compile. It does two jobs. It documents the intent for a reader, and it makes the compiler check that the type uses the parameter that way, so that a later edit that breaks the pattern is caught. TypeScript also accepts `in out T`, which states that `T` is invariant.

## A producer and a consumer

Here is a `Producer` that only returns its `T`, marked `out`, and a `Consumer` that only accepts its `T`, marked `in`. Both members are properties with function types, so the annotations match what the compiler infers:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/annotations

$ cd ~/lab/assignability-and-variance/annotations

$ cat > variance.ts <<'EOF'
interface Producer<out T> {
  make: () => T
}
interface Consumer<in T> {
  take: (value: T) => void
}

const pDog: Producer<{ name: string; breed: string }> = {
  make: () => ({ name: "Rex", breed: "corgi" }),
}
const pAnimal: Producer<{ name: string }> = pDog
console.log(pAnimal.make().name)

const cAnimal: Consumer<{ name: string }> = {
  take: (value) => console.log(value.name),
}
const cDog: Consumer<{ name: string; breed: string }> = cAnimal
cDog.take({ name: "Toby", breed: "beagle" })
EOF

$ tsc --noEmit variance.ts

$ node variance.ts
Rex
Toby
```

`tsc` prints nothing, and the program prints `Rex` and then `Toby`. `const pAnimal: Producer<{ name: string }> = pDog` compiles because `Producer` is covariant in `T`. It only produces a `T`, so a producer of `{ name: string; breed: string }` is safe to use as a producer of `{ name: string }`, because everything that it makes has a `name`. `const cDog: Consumer<{ name: string; breed: string }> = cAnimal` goes the other way, because `Consumer` is contravariant. A consumer that accepts any `{ name: string }` can accept an object that also has a `breed`. The compiler also checked that each annotation matches how its interface uses `T`.

## When the annotation is wrong

If you mark a parameter `out` and then use it in an input position, the type is contravariant or invariant, not covariant, and the compiler rejects the annotation with `TS2636`:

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

`Box` claims `out T`, but `set: (value: T) => void` takes a `T` as input, which makes the type invariant, not covariant. The position `(1,15)` points at the `out` annotation. To check an annotation, the compiler uses two stand-in types, `sub-T` for a more specific `T` and `super-T` for a more general one. The first line of the error says that `out` promises that `Box<sub-T>` is assignable to `Box<super-T>`, and that the promise fails. The next lines trace the failure to the `set` property and its `value` parameter. To fix the error, make the annotation match the type. Remove the annotation and let the compiler infer invariance, write `in out T` to state the invariance or remove `set`, so that the type is covariant.

The error depends on the syntax of `set`, which is a property with a function type. Declare it as a method instead:

```console runnable
$ cat > method.ts <<'EOF'
interface Box<out T> {
  get: () => T
  set(value: T): void
}
EOF

$ tsc --noEmit method.ts
```

`tsc` prints nothing. A method parameter is checked bivariantly, as the variance-of-functions lesson showed, so the compiler accepts `out T`, even though `set` still takes a `T`. Declare members as properties with function types when you want the compiler to check the annotation.

```quiz
id: annot-meaning
question: "What does the `out` in `interface Store<out T>` assert?"
options:
  - text: "`T` is covariant, so `Store<Dog>` is assignable to `Store<Animal>`, and the compiler checks that the type does not take `T` as input"
    correct: true
  - "`T` must be the return type of every method, because `out` marks a return value"
  - "`T` is contravariant, so `Store<Animal>` is assignable to `Store<Dog>`, because values flow out of the caller into the store"
  - "`T` is removed from the emitted JavaScript, because `out` marks a type for erasure"
explain: "`out` declares covariance. The type produces values of `T`, so a store of a subtype can be used as a store of the supertype. The annotation is checked documentation, and if the type takes `T` as input, the compiler reports `TS2636`. `in` declares the opposite, contravariance. Every type is erased from the emitted JavaScript, with or without an annotation."
```

```mistakes
- **Adding annotations by default.** The compiler infers variance without them. Add `in` or `out` when you want to document the variance of a public type and have the compiler check it, not on every type.
- **Mixing up `in` and `out`.** `out` means covariant, for a `T` that the type produces. `in` means contravariant, for a `T` that the type consumes. An `out` parameter that is used as an input gives `TS2636`.
- **Annotating a parameter that is used both ways with `in` or `out`.** If the type both produces and consumes `T`, it is invariant, and `in` alone or `out` alone is an error. Leave it unannotated, or write `in out T`.
- **Expecting a wrong annotation on a method to be caught.** Method parameters are bivariant, so a wrong `out` passes the check when the member is a method. Declare the member as a property with a function type if you want the annotation checked.
- **Writing an annotation that does not match the type.** The handbook warns against it. The compiler uses the annotation when it compares two instantiations of the type, such as a `Consumer<Dog>` and a `Consumer<Animal>`, but it compares a plain object member by member. With an `in` on a method-syntax `Consumer`, the first assignment fails and an object with the same `take` passes.
```

## Practice

```task
id: annot-covariant
title: Mark and use a covariant type
goal: |
  Work in `~/lab/assignability-and-variance/annotations`. Write `reader.ts` with an interface `Reader<out T> { read: () => T }`, a constant `detailed: Reader<{ id: number; tag: string }>` whose `read` returns `{ id: 1, tag: "a" }` and a constant `const basic: Reader<{ id: number }> = detailed`. Print `basic.read().id`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  1
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/annotations
hints:
  - 'Declare `read` as a property with a function type, `read: () => T`, so that the compiler checks the `out` annotation.'
  - 'Because `Reader` is covariant, a `Reader` of the larger object can stand in for a `Reader` of the smaller one.'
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
  Still in `~/lab/assignability-and-variance/annotations`, write `cell.ts` with an interface `Cell<out T> { get: () => T; put: (value: T) => void }`, whose `put` takes a `T` as input and contradicts the `out` annotation. Run `tsc --noEmit cell.ts`, and confirm that the compiler rejects the annotation with `TS2636`.

  The check runs `tsc --noEmit cell.ts`, and its output must mention `TS2636`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/annotations
hints:
  - 'Declare both members as properties with function types, not as methods, so that the compiler checks the annotation.'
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
