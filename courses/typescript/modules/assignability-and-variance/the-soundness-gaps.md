---
id: the-soundness-gaps
title: The soundness gaps
summary: "A type system is sound when a value that type-checks can never turn out at runtime to have a type other than its static type. TypeScript is not sound, on purpose. It gives up a few guarantees so that ordinary JavaScript patterns keep working. This last lesson of the module shows three gaps. `any` turns checking off, array covariance lets a supertype into an array of a subtype, and unchecked index access types `arr[i]` as present when it may be `undefined`. Each example type-checks and then crashes at runtime, so that you know where to be careful and which options close which gap."
minutes: 26
objectives:
  - "Define soundness, and explain that TypeScript gives it up on purpose to stay practical"
  - "Show how `any` turns checking off and lets code that type-checks throw a `TypeError` at runtime"
  - "Explain why the covariance of mutable arrays is unsound and how a `push` breaks it"
  - "Show that `arr[i]` is typed as present even when it is `undefined` at runtime"
  - "Name the options `noUncheckedIndexedAccess` and `noImplicitAny`, and the gap that each one closes"
sources:
  - title: "TypeScript Design Goals (Non-goals)"
    url: https://github.com/microsoft/TypeScript/wiki/TypeScript-Design-Goals
  - title: "TypeScript Handbook: Everyday Types (any)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
resources:
  - title: "tsconfig reference: noUncheckedIndexedAccess"
    url: https://www.typescriptlang.org/tsconfig/#noUncheckedIndexedAccess
    kind: reference
    note: "The reference entry for the option that adds `undefined` to every indexed access, which closes the index gap at the end of this lesson. It is not part of `strict`, so you turn it on yourself."
  - title: "tsconfig reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
    kind: docs
    note: "The reference entry for an option that is part of `strict`. It stops `any` from appearing implicitly, such as on a parameter without a type, so that every `any` left in your code is one that you wrote. It does not close the gap of an explicit `any`, which this lesson shows."
---

## What soundness means and why TypeScript gives some of it up

A type system is *sound* if every value that passes type-checking has, at runtime, the type that the checker gave it, with no exceptions. A sound type system proves that a program never hits a type error at runtime.

TypeScript is not sound, on purpose. Its design goals list a sound or provably correct type system as a non-goal, and they ask for a balance between correctness and productivity instead, so that existing JavaScript keeps working. The result is a small set of gaps, places where code type-checks and still fails at runtime. They are not bugs, because the language allows them on purpose, and part of using TypeScript well is knowing where they are. This lesson shows the three that you are most likely to hit.

## `any`, the gap that you open yourself

`any` turns checking off for a value. You can call any method on a value of type `any`, assign it to any variable and pass it to any parameter, and the compiler reports nothing:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/gaps

$ cd ~/lab/assignability-and-variance/gaps

$ cat > gap-any.ts <<'EOF'
function printFixed(n: number): void {
  console.log(n.toFixed(2))
}
const data: any = "hello"
printFixed(data)
EOF

$ tsc --noEmit gap-any.ts

$ node gap-any.ts
```
```text
TypeError: n.toFixed is not a function
```

`tsc` prints nothing, so the program type-checks. `data` has the type `any`, and `any` is assignable to every type, so the compiler accepts `data` as the argument to `printFixed`, which requires a `number`. At runtime, `data` is the string `"hello"`, which has no `toFixed` method, and the call throws. Node prints the file and line of the crash, the `TypeError` line and a stack trace, and the block above shows only the `TypeError` line. Inside `printFixed`, the static type `number` was wrong as soon as an `any` reached the call.

To hold a value whose type you do not know, use `unknown` instead. With `const data: unknown = "hello"`, the call fails to compile with `TS2345: Argument of type 'unknown' is not assignable to parameter of type 'number'`, and you have to narrow `data` before you pass it. The option `noImplicitAny`, which is part of `strict`, stops `any` from appearing by accident, but an `any` that you write yourself is still unchecked.

## Array covariance: a supertype in a subtype's array

You can fall into this gap without writing `any`. TypeScript treats `Cat[]` as assignable to `Animal[]`, so arrays are covariant in their element type. That is convenient, but it is unsound, because arrays are mutable. Once you hold the array as an `Animal[]`, you can `push` a plain `Animal` into the original `Cat[]`:

```console runnable
$ cat > gap-array.ts <<'EOF'
class Animal {
  name = "?"
}
class Cat extends Animal {
  meow(): string {
    return "mew"
  }
}

const cats: Cat[] = [new Cat()]
const animals: Animal[] = cats
animals.push(new Animal())
console.log(cats[1].meow())
EOF

$ tsc --noEmit gap-array.ts

$ node gap-array.ts
```
```text
TypeError: cats[1].meow is not a function
```

Every line type-checks. Array covariance allows `const animals: Animal[] = cats`, and `animals.push(new Animal())` is allowed, because `push` on an `Animal[]` takes an `Animal`. But `animals` and `cats` are the same array, so `cats[1]` is now a plain `Animal` with no `meow` method, even though its static type is `Cat`. The call `cats[1].meow()` throws. This is the method exception from the variance-of-functions lesson, seen from the other side. `push` is a method, so its parameter is checked bivariantly, and that is what keeps `Cat[]` assignable to `Animal[]`.

When you pass an array to code that should only read it, give it a `readonly` type. With `const animals: readonly Animal[] = cats`, the `push` line fails with `TS2339: Property 'push' does not exist on type 'readonly Animal[]'`.

## Unchecked index access

The last gap is easy to miss. Indexing an array, or an object with an index signature, gives the element type, never `T | undefined`, even when the index might be out of range:

```console runnable
$ cat > gap-index.ts <<'EOF'
const names: string[] = ["alice"]
const second: string = names[1]
console.log(second.toUpperCase())
EOF

$ tsc --noEmit gap-index.ts

$ node gap-index.ts
```
```text
TypeError: Cannot read properties of undefined (reading 'toUpperCase')
```

`names[1]` has the type `string`, so `const second: string = names[1]` type-checks. The array has one element, so `names[1]` is `undefined` at runtime, and `second.toUpperCase()` throws. By default, TypeScript assumes that every index is in range. Unlike the other two gaps, this one has an option that closes it. `noUncheckedIndexedAccess` adds `undefined` to the type of every indexed access, so you have to check the value:

```console runnable
$ tsc --noEmit --noUncheckedIndexedAccess gap-index.ts
gap-index.ts(2,7): error TS2322: Type 'string | undefined' is not assignable to type 'string'.
  Type 'undefined' is not assignable to type 'string'.
```

With the option on, `names[1]` has the type `string | undefined`. The position `(2,7)` points at `second`, and the assignment to a plain `string` fails with `TS2322`. The second line of the error names `undefined` as the part that does not fit. You now have to narrow the value before you use it. The option is not part of `strict`, because it adds a check to every array read. In a codebase where an index can be out of range, it turns this gap into a compile error.

```quiz
id: gaps-which-flag
question: "Which gap does `noUncheckedIndexedAccess` close?"
options:
  - text: "An indexed access typed as present when it may be `undefined` at runtime, because the option adds `undefined` to its type"
    correct: true
  - "A value of type `any` passed where a `number` is required, because the option checks every argument"
  - "A `Cat[]` assigned to an `Animal[]` and then changed, because the option checks writes to arrays"
  - "A fresh object literal with an extra property, because the option checks object keys"
explain: "`noUncheckedIndexedAccess` gives `arr[i]` and `obj[key]` the type `T | undefined`, which closes the index gap. No single option removes the `any` gap or array covariance. You avoid `any`, and you pass arrays as `readonly` where code should not change them. A fresh literal with an extra property is already an error without any option."
```

```mistakes
- **Treating a clean `tsc` run as proof that no type errors remain.** TypeScript is unsound by design. A clean run rules out the mistakes that the checker covers, not the gaps that it leaves open on purpose.
- **Using `any` as a quick fix.** It turns checking off for that value and for every value that comes from it. Use `unknown` and narrow, or write the real type.
- **Forgetting that mutable arrays are covariant.** Assigning a `Sub[]` to a `Super[]` is allowed, and a later `push` of a `Super` puts the wrong kind of value into the original array. When you pass an array under a wider element type, make it `readonly`.
- **Assuming that `arr[i]` is always there.** Without `noUncheckedIndexedAccess`, the type says that the element is present, but at runtime it may be `undefined`. Check every read whose index might be out of range.
```

## Practice

```task
id: gaps-observe
title: Watch a type lie at runtime
goal: |
  Work in `~/lab/assignability-and-variance/gaps`. Write `hole.ts` with a constant `const xs: number[] = [1]` and a constant `const got: number = xs[5]`, and print `got`. The static type of `got` is `number`, but index `5` is out of range.

  The file must type-check with `tsc --noEmit`, and the output must be exactly the value that the array holds at that index:

  ```
  undefined
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/gaps
hints:
  - 'Without `noUncheckedIndexedAccess`, `tsc --noEmit` accepts `xs[5]` as a `number`, and that is the gap.'
  - 'At runtime, `xs[5]` is `undefined`, and `console.log(undefined)` prints `undefined`.'
  - 'Do not add a check, because the task is to see the unsound result.'
checks:
  - name: The out-of-range index type-checks as a number
    run: cd /home/learner/lab/assignability-and-variance/gaps && tsc --noEmit hole.ts && echo clean
    expect: clean
  - name: At runtime the value is undefined
    run: cd /home/learner/lab/assignability-and-variance/gaps && node hole.ts
    expect: undefined
solution: |
  cd ~/lab/assignability-and-variance/gaps
  cat > hole.ts <<'EOF'
  const xs: number[] = [1]
  const got: number = xs[5]
  console.log(got)
  EOF
  node hole.ts
```

```task
id: gaps-close
title: Close the gap with a flag
goal: |
  Still in `~/lab/assignability-and-variance/gaps`, write `guarded.ts` with the same code as `hole.ts`. This time, compile it with `tsc --noEmit --noUncheckedIndexedAccess guarded.ts`, and confirm that the compiler rejects the assignment with `TS2322`, because `xs[5]` now has the type `number | undefined`.

  The check runs `tsc --noEmit --noUncheckedIndexedAccess guarded.ts`, and its output must mention `TS2322`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/gaps
hints:
  - 'The code is the same, and only the compiler option differs.'
  - 'Under `--noUncheckedIndexedAccess`, `xs[5]` is `number | undefined`.'
  - 'Assigning `number | undefined` to a plain `number` gives `TS2322`.'
checks:
  - name: With the flag on, the indexed read no longer fits a plain number
    run: cd /home/learner/lab/assignability-and-variance/gaps && tsc --noEmit --noUncheckedIndexedAccess guarded.ts 2>&1 | grep -q 'TS2322' && echo found
    expect: found
solution: |
  cd ~/lab/assignability-and-variance/gaps
  cat > guarded.ts <<'EOF'
  const xs: number[] = [1]
  const got: number = xs[5]
  console.log(got)
  EOF
  tsc --noEmit --noUncheckedIndexedAccess guarded.ts
```
