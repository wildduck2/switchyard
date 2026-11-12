---
id: inference-sites-and-priority
title: "Inference sites and priority"
summary: "When you call a generic function without type arguments, the compiler works out each type parameter by looking at every place it appears — each one is an inference *site*. With one site the answer is obvious; with several, the compiler combines or prioritises them, and the first argument's site can fix a literal type the later ones must then match. This lesson shows where inference sites come from, what happens when two sites agree or disagree, how a return-position annotation feeds inference from the outside, and what the compiler falls back to when there is no site at all."
minutes: 24
objectives:
  - "Identify the inference sites for a type parameter in a call"
  - "Predict the result when two sites supply the same or different types"
  - "See the first argument fix a literal that later arguments must match"
  - "Use a return-position annotation as an inference site"
  - "Know the fallback when a type parameter has no inference site"
sources:
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
  - title: "TypeScript Handbook: Generics — Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#working-with-generic-type-variables
resources:
  - title: "TypeScript Handbook: Contextual Typing"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html#contextual-typing
    kind: docs
    note: "How a type flows inward from the surrounding context — the mechanism behind a return-position annotation acting as an inference site. This lesson uses it; the handbook section is the fuller account."
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
    kind: reference
    note: "When there is no inference site, a constrained parameter can fall back to its constraint. The module [[generic-constraints-and-defaults]] is the full treatment; here it is just the fallback."
---

## What an inference site is

When you call `identity<T>(x)` as `identity("hi")` without writing `<string>`, the compiler has to discover `T` on its own. It does that by finding every position where `T` appears in the signature and reading a type off the matching argument. Each such position is an **inference site**. For `identity<T>(x: T)` there is one site — the parameter `x` — and the argument `"hi"` fixes `T`.

Most calls have exactly one site per parameter and the result is unsurprising. The interesting behaviour starts when a type parameter appears in more than one place, because then the compiler has several candidates to reconcile.

## Two sites that disagree

Give a function two parameters of the same type `T` and you create two inference sites for one parameter. Pass arguments that disagree, and watch which site wins:

```console runnable
$ mkdir -p ~/lab/infer-and-inference

$ cd ~/lab/infer-and-inference

$ cat > sites.ts <<'EOF'
declare function pair<T>(a: T, b: T): T
const r = pair("x", 1)
EOF

$ tsc --noEmit sites.ts
sites.ts(2,21): error TS2345: Argument of type '1' is not assignable to parameter of type '"x"'.
```

The error is the tell. The compiler read the **first** argument, fixed `T` to the literal type `"x"`, and then checked the second argument against it — `1` is not `"x"`, so `TS2345` points at the second argument, not the first. The first argument's site had priority and set `T`; the later site had to conform. Flip the arguments and the roles flip with them:

```console runnable
$ cat > flip.ts <<'EOF'
declare function pair<T>(a: T, b: T): T
const r = pair(1, "x")
EOF

$ tsc --noEmit flip.ts
flip.ts(2,19): error TS2345: Argument of type '"x"' is not assignable to parameter of type '1'.
```

Now `T` is fixed to `1` by the first argument, and `"x"` is the one rejected. The position of the sites in the argument list, not the types themselves, decided which won.

```quiz
id: sites-priority
question: "For `declare function pair<T>(a: T, b: T): T`, why does `pair(true, 0)` report the error on the second argument?"
options:
  - text: "The first argument fixes `T` to `true`, so the second must match it and `0` does not"
    correct: true
  - "The second argument is always checked more strictly"
  - "`0` is a falsy value and cannot be inferred"
  - "The compiler infers `T` as `never` and rejects everything"
explain: "The first argument's inference site has priority and fixes `T` to the literal `true`. The second site must then conform, and `0` is not `true`, so the error lands on the second argument."
```

## When the sites agree

When the two arguments are compatible, the compiler settles on a type both sites accept — and for two string literals, that is the widened type `string`:

```console runnable
$ cat > agree.ts <<'EOF'
declare function pair<T>(a: T, b: T): T
const r = pair("x", "y")
const bad: number = r
EOF

$ tsc --noEmit agree.ts
agree.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

`pair("x", "y")` gives `T` as `string`, so `r` is `string` — the second line only exists to reveal it, and it does: `string` is not assignable to `number`. Two agreeing sites produced one clean type. (If you needed the literal types kept here, a `const` type parameter would do it — the subject of [[generic-constraints-and-defaults]].)

## The return position as a site

Arguments are not the only inference sites. When a type parameter appears in the return type, the annotation on the receiving variable feeds inference from the outside — the compiler reads the expected type and pushes it inward. A function with a type parameter only in its return position has no argument to learn from, so this outside context is the only site:

```console runnable
$ cat > context.ts <<'EOF'
declare function create<T>(): T
const n: number = create()
const s = create()
const bad: never = s
EOF

$ tsc --noEmit context.ts
context.ts(4,7): error TS2322: Type 'unknown' is not assignable to type 'never'.
```

Two calls, two outcomes. `const n: number = create()` type-checks with no error: the annotation `number` is an inference site, so `T` becomes `number`. But `const s = create()` has no annotation and no argument — *no* inference site at all — so the compiler falls back, and `T` becomes `unknown`. The last line proves it: `s` is `unknown`, not `never`. A type parameter with no site to read from does not error; it resolves to its constraint, or to `unknown` when it is unconstrained.

```quiz
id: sites-fallback
question: "For `declare function create<T>(): T`, what is the type of `const s = create()` with no annotation?"
options:
  - text: "`unknown` — there is no inference site, so an unconstrained `T` falls back to `unknown`"
    correct: true
  - "`never` — nothing was inferred"
  - "`any` — inference failed silently"
  - "It is a compile error — `T` cannot be resolved"
explain: "With no argument and no contextual annotation, `T` has no inference site. An unconstrained type parameter falls back to `unknown` rather than erroring. Giving the variable a type annotation supplies the missing site."
```

```mistakes
- **Assuming two sites always union.** For `pair<T>(a: T, b: T)` the first argument fixes `T` to a literal and the second must match it — a mismatch is `TS2345`, not a union. The sites are prioritised, not merged.
- **Reading the error on the wrong argument.** When the first argument sets `T`, the error lands on the *later* argument that failed to match. The fix is often the first argument, not the one the error points at.
- **Forgetting the return position is a site.** A variable's type annotation feeds inference inward. `const n: number = create()` works precisely because the annotation is an inference site.
- **Expecting a missing site to error.** A type parameter with no site resolves to its constraint, or `unknown` when unconstrained — quietly. If you wanted a specific type, supply a site with an argument or an annotation.
```

## Practice

```task
id: sites-first-wins
title: Watch the first argument fix the type
goal: |
  Work in `~/lab/infer-and-inference`. Write `fix.ts` with `declare function same<T>(a: T, b: T): T` and a call `const r = same(10, "ten")` that passes two disagreeing arguments.

  Run `tsc --noEmit fix.ts` and confirm the first argument fixed `T` to `10`, so the error lands on the second argument:

  ```
  fix.ts(2,20): error TS2345: Argument of type '"ten"' is not assignable to parameter of type '10'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Both parameters share the type `T`, making two inference sites.'
  - 'The first argument `10` fixes `T` to the literal `10`.'
  - 'The error points at the second argument, which must match.'
checks:
  - name: The error shows T fixed to 10 by the first argument
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit fix.ts 2>&1 | grep -q "parameter of type '10'" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > fix.ts <<'EOF'
  declare function same<T>(a: T, b: T): T
  const r = same(10, "ten")
  EOF
  tsc --noEmit fix.ts
```

```task
id: sites-annotation
title: Supply the site with an annotation
goal: |
  Still in `~/lab/infer-and-inference`, write `annotate.ts` with `declare function blank<T>(): T`. First show that an annotation supplies the inference site by writing `const ok: string = blank()`, which must type-check. Then add `const loose = blank()` and `const bad: never = loose` to prove that without a site the result is `unknown`.

  Running `tsc --noEmit annotate.ts` must report exactly one error, on the `never` line:

  ```
  annotate.ts(4,7): error TS2322: Type 'unknown' is not assignable to type 'never'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The annotation on `const ok: string` is the inference site that sets `T`.'
  - 'With no annotation and no argument, `T` falls back to `unknown`.'
  - 'Only the `never` line should error; the `string` line is clean.'
checks:
  - name: The annotated call is fine and the unannotated one is unknown
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit annotate.ts 2>&1 | grep -q "Type 'unknown' is not assignable to type 'never'" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > annotate.ts <<'EOF'
  declare function blank<T>(): T
  const ok: string = blank()
  const loose = blank()
  const bad: never = loose
  EOF
  tsc --noEmit annotate.ts
```
