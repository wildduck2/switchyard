---
id: the-soundness-gaps
title: The soundness gaps
summary: "A type system is *sound* when a value that type-checks can never, at runtime, turn out to have a different type than its static type claims. TypeScript is deliberately not sound: it trades a handful of guarantees for practicality, so that ordinary JavaScript patterns keep working. This capstone collects the main holes — `any`, which opts out of checking entirely; mutable-array covariance, which lets you smuggle a supertype into a subtype's array; and unchecked index access, which types `arr[i]` as present when it may be `undefined` — each shown type-checking clean and then crashing at runtime, so you know exactly where to be careful and which flags close which hole."
minutes: 26
objectives:
  - "Define soundness and explain that TypeScript trades it for practicality by design"
  - "Show how `any` disables checking and produces a runtime `TypeError` from clean code"
  - "Explain why mutable-array covariance is unsound and how a `push` exploits it"
  - "Show that `arr[i]` is typed as present even when it is `undefined` at runtime"
  - "Name the flags — `noUncheckedIndexedAccess`, `noImplicitAny` — that close specific gaps"
sources:
  - title: "TypeScript Design Goals (Non-goals)"
    url: https://github.com/microsoft/TypeScript/wiki/TypeScript-Design-Goals
  - title: "TypeScript Handbook: Everyday Types (any)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
resources:
  - title: "tsconfig reference: noUncheckedIndexedAccess"
    url: https://www.typescriptlang.org/tsconfig/#noUncheckedIndexedAccess
    kind: reference
    note: "The flag that makes every indexed access include `undefined`, closing the array- and object-index gap this lesson ends on. Not part of `strict`; turn it on deliberately."
  - title: "tsconfig reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
    kind: docs
    note: "Part of `strict`. It stops `any` from appearing *implicitly* (an untyped parameter, a failed inference), so the only `any` left in your code is one you wrote on purpose. It does not remove the explicit-`any` hole shown here."
---

## What soundness means, and why TypeScript gives some up

A type system is **sound** if it never lets a lie through: whenever a value passes type-checking, its real runtime type truly matches its static type, with no exceptions. A fully sound system can *prove* your program never hits a type error at runtime.

TypeScript is, on purpose, **not** sound. Its design goals say so outright — a sound, provably correct type system is listed as a *non-goal*, traded away to keep the language practical over the messy reality of existing JavaScript. The result is a small set of **gaps**: places where code type-checks cleanly and still blows up at runtime. They are not bugs. They are deliberate, and the professional skill is knowing where they are. This lesson walks the three you will actually hit.

## `any`: the hole you open yourself

`any` is the complete escape hatch. A value typed `any` is exempt from all checking — you can call anything on it, assign it anywhere, pass it to any parameter — and the compiler says nothing. That makes it the single largest source of runtime type errors in TypeScript code:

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
TypeError: n.toFixed is not a function
```

`tsc` is silent — the program type-checks. `data` is typed `any`, so passing it to `printFixed`, which demands a `number`, raises no objection: `any` is assignable to everything. At runtime `data` is the string `"hello"`, strings have no `toFixed`, and the call throws. The static type `number` was a lie the moment `any` entered the picture. This is why the advice is to avoid `any` and reach for `unknown` when you must hold a value of unknown type — `unknown` forces you to narrow before you use it, so the hole closes. The `noImplicitAny` flag (part of `strict`) stops `any` arising by accident; an `any` you *write* is still yours to account for.

## Array covariance: a supertype smuggled in

Here is a gap you can fall into without ever writing `any`. TypeScript treats `Cat[]` as assignable to `Animal[]` — arrays are **covariant** in their element type. That is convenient and reads naturally, but it is unsound, because arrays are **mutable**: once you have the array under its `Animal[]` type, you can `push` a plain `Animal` into what is really a `Cat[]`.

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
TypeError: cats[1].meow is not a function
```

Every line type-checks. `const animals: Animal[] = cats` is allowed by array covariance; `animals.push(new Animal())` is allowed because `push` takes an `Animal` and that is exactly what we pass. But `animals` and `cats` are the **same array**, so `cats[1]` is now a bare `Animal` with no `meow`, even though its static type is `Cat`. Calling `cats[1].meow()` throws. This is the method-bivariance hole from the variance lesson, seen from the other side: `Array`'s `push` is a *method*, so its parameter is checked bivariantly, which is the precise mechanism that lets covariant arrays stay assignable. Convenient, and unsound.

## Unchecked index access: present until it isn't

The last gap is the one you meet most and notice least. Indexing an array or an object with an index signature gives you the element type — never `T | undefined` — even though the index might be out of range:

```console runnable
$ cat > gap-index.ts <<'EOF'
const names: string[] = ["alice"]
const second: string = names[1]
console.log(second.toUpperCase())
EOF

$ tsc --noEmit gap-index.ts

$ node gap-index.ts
TypeError: Cannot read properties of undefined (reading 'toUpperCase')
```

`names[1]` is typed `string`, so `const second: string = names[1]` type-checks, but the array has one element and index `1` is `undefined` at runtime. `second.toUpperCase()` then throws. By default TypeScript assumes every index is in range. Unlike the other two gaps, this one has a dedicated flag that closes it: **`noUncheckedIndexedAccess`** makes every indexed access include `undefined`, forcing you to check:

```console runnable
$ tsc --noEmit --noUncheckedIndexedAccess gap-index.ts
gap-index.ts(2,7): error TS2322: Type 'string | undefined' is not assignable to type 'string'.
  Type 'undefined' is not assignable to type 'string'.
```

Now `names[1]` is `string | undefined`, the assignment to a plain `string` is `TS2322`, and you are made to narrow before you use the value. The flag is not part of `strict` — it is opt-in, because it adds friction to every array read — but on a codebase where out-of-range access is a real risk, it is the switch that turns this silent gap into a caught error.

```quiz
id: gaps-which-flag
question: "Which gap does `noUncheckedIndexedAccess` close?"
options:
  - text: "Indexed access typed as present when it may be `undefined` at runtime"
    correct: true
  - "A value typed `any` being passed where a `number` is required"
  - "A `Cat[]` being assigned to an `Animal[]` and mutated"
  - "A fresh object literal with an extra property"
explain: "`noUncheckedIndexedAccess` makes `arr[i]` and `obj[key]` yield `T | undefined`, closing the unchecked-index gap. The `any` hole and array covariance have no single flag that removes them — you avoid `any` and watch array mutation by hand."
```

```mistakes
- **Treating a clean `tsc` as proof of no type errors.** It is not — TypeScript is unsound by design. A green compile rules out the mistakes the checker covers, not the gaps it deliberately leaves open.
- **Using `any` as a quick fix.** It disables checking for that value entirely and every value it touches. Use `unknown` and narrow, or write the real type.
- **Forgetting arrays are mutably covariant.** Assigning a `Sub[]` to a `Super[]` is allowed, and a later `push` of a `Super` corrupts the original. Be wary of handing an array out under a wider element type.
- **Assuming `arr[i]` is always there.** Without `noUncheckedIndexedAccess` the type says present; runtime may say `undefined`. Guard reads whose index you cannot prove is in range.
```

## Practice

```task
id: gaps-observe
title: Watch a type lie at runtime
goal: |
  Work in `~/lab/assignability-and-variance/gaps`. Write `hole.ts` with `const xs: number[] = [1]` and `const got: number = xs[5]`, then `console.log(got)`. The static type of `got` is `number`, but index `5` is out of range.

  The file must type-check with a bare `tsc --noEmit`, and running it prints the value that is really there:

  ```
  undefined
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/gaps
hints:
  - 'A bare `tsc --noEmit` accepts `xs[5]` as a `number` — that is the gap.'
  - 'At runtime `xs[5]` is `undefined`, and `console.log(undefined)` prints `undefined`.'
  - 'Do not add any guard; the point is to see the unsound result.'
checks:
  - name: The out-of-range index type-checks as a number
    run: cd /home/learner/lab/assignability-and-variance/gaps && tsc --noEmit hole.ts && echo clean
    expect: clean
  - name: At runtime the value is actually undefined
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
  Still in `~/lab/assignability-and-variance/gaps`, reuse the same code in `guarded.ts` (`const xs: number[] = [1]`, `const got: number = xs[5]`). This time compile it with `--noUncheckedIndexedAccess` and confirm the compiler now rejects the assignment with `TS2322`, because `xs[5]` has become `number | undefined`.

  Run the check command below; it must report `TS2322`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/gaps
hints:
  - 'The code is unchanged; only the compiler flag differs.'
  - 'Under `--noUncheckedIndexedAccess`, `xs[5]` is `number | undefined`.'
  - 'Assigning `number | undefined` to a plain `number` is `TS2322`.'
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
