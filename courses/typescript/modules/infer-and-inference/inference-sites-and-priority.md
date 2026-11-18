---
id: inference-sites-and-priority
title: "Inference sites and priority"
summary: "When you call a generic function without type arguments, the compiler works out each type parameter from every place where it appears. Each of those places is an inference site. With one site the answer is clear. With several, the compiler combines the candidates when it can, and when it cannot, the first candidate fixes the type and the other arguments must match it. This lesson shows where inference sites come from, what happens when two sites agree or disagree, how an annotation on the receiving variable feeds inference and what the compiler falls back to when there is no site at all."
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
  - title: "TypeScript Handbook: Generics (Type Inference)"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#working-with-generic-type-variables
resources:
  - title: "TypeScript Handbook: Contextual Typing"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html#contextual-typing
    kind: docs
    note: "How a type flows in from the surrounding context, which is how an annotation on the receiving variable becomes an inference site. This lesson uses it, and the handbook section explains it in full."
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
    kind: reference
    note: "When there is no inference site, a constrained type parameter falls back to its constraint. [[generic-constraints-and-defaults]] covers constraints and defaults in full, and this lesson uses only the fallback."
---

## What an inference site is

When you call `identity<T>(x: T)` as `identity("hi")`, without a type argument, the compiler has to work out `T` itself. It finds every position where `T` appears in the signature and reads a type from the matching argument. Each such position is an *inference site*. For `identity<T>(x: T)` there is one site, the parameter `x`, and the argument `"hi"` fixes `T`.

Most calls have one site for each type parameter, and the result is what you expect. The behavior gets more interesting when a type parameter appears in more than one place, because then the compiler has several candidates to combine.

## Two sites that disagree

Give a function two parameters of the same type `T` and you create two inference sites for one type parameter. Pass arguments that disagree and see which site wins:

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

The error shows what happened. The compiler collected a candidate from each site, `"x"` and `1`. The two have no common supertype, and the compiler does not join unrelated candidates into a union, so it took the first candidate and fixed `T` to the literal type `"x"`. It then checked each argument against `"x"`, and `1` does not match, so `TS2345` points at the second argument. Swap the arguments and the roles swap with them:

```console runnable
$ cat > flip.ts <<'EOF'
declare function pair<T>(a: T, b: T): T
const r = pair(1, "x")
EOF

$ tsc --noEmit flip.ts
flip.ts(2,19): error TS2345: Argument of type '"x"' is not assignable to parameter of type '1'.
```

Now the first argument fixes `T` to `1`, and `"x"` is rejected. The order of the arguments decided which candidate won, not the types themselves.

```quiz
id: sites-priority
question: "For `declare function pair<T>(a: T, b: T): T`, why does `pair(true, 0)` report the error on the second argument?"
options:
  - text: "`true` and `0` have no common supertype, so `T` takes the first candidate, `true`, and `0` does not match it"
    correct: true
  - "The second argument is always checked more strictly"
  - "`0` is a falsy value and cannot be inferred"
  - "The compiler infers `T` as `never` and rejects everything"
explain: "The two candidates, `true` and `0`, have no common supertype, so the compiler takes the first one and fixes `T` to the literal `true`. Every argument is then checked against `true`, and `0` does not match, so the error lands on the second argument."
```

## When the sites agree

When the candidates share a base type, the compiler joins them into a union. Two string literals both have the base type `string`, so `T` becomes the union of the two literals:

```console runnable
$ cat > agree.ts <<'EOF'
declare function pair<T>(a: T, b: T): T
const r = pair("x", "y")
const bad: "z" = r
EOF

$ tsc --noEmit agree.ts
agree.ts(3,7): error TS2322: Type '"x" | "y"' is not assignable to type '"z"'.
  Type '"x"' is not assignable to type '"z"'.
```

`pair("x", "y")` gives `T` as `"x" | "y"`, so `r` has that type, and the last line exists only to reveal it. The second line of the error checks the first member of the union. The literal types survive because `T` is the whole return type. When `T` appears only inside the return type, as in `T[]`, or not in it at all, the compiler first widens each literal candidate, and the same call gives `T` as `string`.

## The return position as a site

Arguments are not the only inference sites. When a type parameter appears in the return type, the type annotation on the receiving variable also feeds inference: the compiler reads the expected type and uses it as a candidate. A function whose type parameter appears only in its return type has no argument to learn from, so this context is its only site:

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

The two calls give different results. `const n: number = create()` type-checks with no error, because the annotation `number` is an inference site, so `T` becomes `number`. `const s = create()` has no annotation and no argument, so it has no inference site at all. The compiler falls back, and `T` becomes `unknown`, as the error on the last line shows. A type parameter with no site to read from is not an error. It resolves to its default if it has one, otherwise to its constraint, and to `unknown` when it has neither.

```quiz
id: sites-fallback
question: "For `declare function create<T>(): T`, what is the type of `const s = create()` with no annotation?"
options:
  - text: "`unknown`, because there is no inference site and an unconstrained `T` falls back to `unknown`"
    correct: true
  - "`never`, because nothing was inferred"
  - "`any`, because inference failed silently"
  - "It is a compile error, because `T` cannot be resolved"
explain: "With no argument and no annotation, `T` has no inference site. A type parameter with no constraint and no default falls back to `unknown` instead of causing an error. A type annotation on the variable supplies the missing site."
```

```mistakes
- **Assuming two sites always give a union.** For `pair<T>(a: T, b: T)`, candidates with different base types, such as `"x"` and `1`, are not joined. The first one fixes `T`, and the other argument fails with `TS2345`. Only candidates that share a base type, such as `"x"` and `"y"`, combine into a union.
- **Reading the error on the wrong argument.** When the first argument sets `T`, the error lands on the later argument that failed to match. The fix is often in the first argument, not in the one the error points at.
- **Forgetting that the return position is a site.** A variable's type annotation feeds inference. `const n: number = create()` works because the annotation is an inference site.
- **Expecting a missing site to cause an error.** A type parameter with no site resolves silently to its default, its constraint or `unknown`. If you want a specific type, supply a site with an argument or an annotation.
```

## Practice

```task
id: sites-first-wins
title: Watch the first argument fix the type
goal: |
  Work in `~/lab/infer-and-inference`. Write `fix.ts` with `declare function same<T>(a: T, b: T): T` and a call `const r = same(10, "ten")` that passes two disagreeing arguments.

  Run `tsc --noEmit fix.ts` and confirm that the first argument fixed `T` to `10`, so the error lands on the second argument:

  ```
  fix.ts(2,20): error TS2345: Argument of type '"ten"' is not assignable to parameter of type '10'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Both parameters have the type `T`, so the call has two inference sites.'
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
  Still in `~/lab/infer-and-inference`, write `annotate.ts` with `declare function blank<T>(): T`. First show that an annotation supplies the inference site by writing `const ok: string = blank()`, which must type-check. Then add `const loose = blank()` and `const bad: never = loose` to show that without a site the result is `unknown`.

  Running `tsc --noEmit annotate.ts` must report exactly one error, on the `never` line:

  ```
  annotate.ts(4,7): error TS2322: Type 'unknown' is not assignable to type 'never'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The annotation on `const ok: string` is the inference site that sets `T`.'
  - 'With no annotation and no argument, `T` falls back to `unknown`.'
  - 'Only the `never` line should cause an error, and the `string` line is clean.'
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
