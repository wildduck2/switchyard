---
id: predicates-in-arrays
title: "Predicates in arrays"
summary: "Filtering an array of a union type should leave you with the narrower type, and modern TypeScript often arranges that automatically — since 5.5 it infers a type predicate for a simple inline callback, so `filter(x => x !== null)` returns `number[]` from a `(number | null)[]`. This lesson shows where that inference works, where it quietly stops (a named helper typed `: boolean`, and `filter(Boolean)`), the error the un-narrowed element type causes downstream, and the reliable fix: a reusable guard whose return type is an explicit `x is T`."
minutes: 25
objectives:
  - "Narrow an array through `filter` and keep the resulting element type"
  - "Use modern inferred type predicates for a simple inline callback"
  - "Recognize where inference stops: a named `: boolean` helper and `filter(Boolean)`"
  - "See the error an un-narrowed union element type causes downstream"
  - "Write a reusable guard with an explicit `x is T` predicate"
sources:
  - title: "TypeScript 5.5 release notes: Inferred type predicates"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-5.html#inferred-type-predicates
  - title: "MDN: Array.prototype.filter"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/filter
  - title: "TypeScript Handbook: Using type predicates"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
resources:
  - title: "TypeScript 5.5 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-5.html
    kind: reference
    note: "The release that taught the compiler to infer a type predicate for simple functions, so `filter` narrows without an explicit annotation in the common case."
  - title: "MDN: Boolean"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Boolean
    kind: reference
    note: "The `Boolean` function used as `filter(Boolean)`. Its type is not a predicate over the element, which is why that idiom does not narrow the array."
---

## The filter narrowing problem

You have a `(number | null)[]` and you filter out the nulls. At runtime you clearly end up with only numbers — but historically the *type* did not follow. `filter`'s callback returned a plain `boolean`, which carries no narrowing, so the result stayed `(number | null)[]` and every element still had to be checked for null again. The whole point of filtering was lost at the type level.

Modern TypeScript fixes the common case on its own. Since version 5.5, the compiler **infers a type predicate** for a simple callback whose body obviously tests the parameter. So a plain inline arrow narrows now:

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/predicates-in-arrays

$ cd ~/lab/type-guards-and-assertions/predicates-in-arrays

$ cat > inline.ts <<'EOF'
const maybe: (number | null)[] = [1, null, 2, null, 3]
const kept = maybe.filter(x => x !== null)
EOF

$ tsc --declaration --emitDeclarationOnly inline.ts

$ cat inline.d.ts
declare const maybe: (number | null)[];
declare const kept: number[];
```

`kept` is `number[]`, not `(number | null)[]`. The compiler looked at `x => x !== null`, saw that returning true means `x` is not null, and inferred the predicate `x is number` for you. No annotation required. For the everyday "drop the nulls" filter, narrowing is now automatic.

## Where inference stops

The inference only fires when the compiler can follow a simple function. Move the same check into a **named helper typed `: boolean`**, and it stops — the explicit `boolean` return type is taken at face value, and nothing narrows:

```console runnable
$ cat > helper.ts <<'EOF'
function isPresent(x: number | null): boolean {
  return x !== null
}
const maybe: (number | null)[] = [1, null, 2, null, 3]
const kept = maybe.filter(isPresent)
EOF

$ tsc --declaration --emitDeclarationOnly helper.ts

$ cat helper.d.ts
declare function isPresent(x: number | null): boolean;
declare const maybe: (number | null)[];
declare const kept: (number | null)[];
```

`kept` is back to `(number | null)[]`. The helper's body is the same check, but the moment you write `: boolean` as the return type you have told the compiler "this is just a boolean," and it believes you. Inference happens for anonymous callbacks it can analyse, not for a function that already declares a non-predicate return type.

This is not cosmetic — the un-narrowed element type breaks the next operation. Try to sum the kept values and each element is still possibly null:

```console runnable
$ cat > sum.ts <<'EOF'
function isPresent(x: number | null): boolean {
  return x !== null
}
const maybe: (number | null)[] = [1, null, 2, null, 3]
const kept = maybe.filter(isPresent)
const total = kept.reduce((a, b) => a + b, 0)
console.log(total)
EOF

$ tsc --noEmit --strict sum.ts
sum.ts(6,37): error TS18047: 'a' is possibly 'null'.
sum.ts(6,41): error TS18047: 'b' is possibly 'null'.
```

`TS18047` on both operands — `kept` is `(number | null)[]`, so `a` and `b` in the reduce are `number | null`, and `a + b` is rejected. The filter removed the nulls at runtime, but the type never learned that, so the compiler still guards against them. The fix is to make the helper narrow.

```quiz
id: pia-helper-boolean
question: "`const kept = arr.filter(isPresent)` where `isPresent(x: number | null): boolean`. What is the type of `kept`?"
options:
  - text: "`(number | null)[]` — a helper with an explicit `boolean` return type does not narrow the array"
    correct: true
  - "`number[]` — the compiler always infers the predicate"
  - "`boolean[]`"
  - "`unknown[]`"
explain: "Inferred type predicates apply to simple callbacks the compiler analyses, not to a named function that already declares a `boolean` return type. To narrow through such a helper, give it a `x is T` predicate."
```

## The reliable fix: an explicit predicate

Whenever you want narrowing you can count on — across TypeScript versions, and through named helpers — give the predicate explicitly. For a one-off, annotate the inline callback:

```console runnable
$ cat > predicate.ts <<'EOF'
const maybe: (number | null)[] = [1, null, 2, null, 3]
const kept = maybe.filter((x): x is number => x !== null)
console.log(kept)
console.log(kept.reduce((a, b) => a + b, 0))
EOF

$ node predicate.ts
[ 1, 2, 3 ]
6
```

The `(x): x is number` return annotation makes the narrowing explicit; `kept` is `number[]`, so the reduce is allowed and the program prints the filtered array and its sum. For a check you use in more than one place, lift it into a reusable **generic guard** — one function that narrows any `T | null` array:

```console runnable
$ cat > compact.ts <<'EOF'
function isPresent<T>(x: T | null): x is T {
  return x !== null
}
const nums: (number | null)[] = [1, null, 2, null, 3]
const kept = nums.filter(isPresent)
console.log(kept.reduce((a, b) => a + b, 0))
EOF

$ node compact.ts
6
```

`isPresent<T>(x: T | null): x is T` narrows a `(number | null)[]` to `number[]`, a `(string | null)[]` to `string[]`, and so on — because the predicate is explicit, the helper narrows where the `: boolean` version did not. This little guard is worth keeping in a project's utilities; it is the type-safe `compact`. The generic machinery behind `<T>` is the subject of the [[generics]] module.

## One more that does not narrow

A popular shorthand for "drop the falsy values" is `filter(Boolean)`. It works at runtime, but `Boolean`'s type is not a predicate over the element, so it does not narrow either:

```console runnable
$ cat > truthy.ts <<'EOF'
const words: (string | null)[] = ["a", null, "b"]
const kept = words.filter(Boolean)
EOF

$ tsc --declaration --emitDeclarationOnly truthy.ts

$ cat truthy.d.ts
declare const words: (string | null)[];
declare const kept: (string | null)[];
```

`kept` stays `(string | null)[]`. `filter(Boolean)` is convenient but gives you nothing at the type level — reach for an explicit predicate or the generic guard when you want the narrow type, which is most of the time.

```quiz
id: pia-explicit
question: "What reliably narrows `(number | null)[]` to `number[]` through `filter`, including via a reusable helper?"
options:
  - text: "A callback or helper whose return type is an explicit predicate, like `(x): x is number => x !== null`"
    correct: true
  - "`filter(Boolean)`"
  - "A helper typed `(x: number | null): boolean`"
  - "Adding `as number[]` after the filter"
explain: "An explicit `x is T` return type carries the narrowing through `filter` every time. `filter(Boolean)` and a `: boolean` helper do not narrow, and an `as number[]` cast is an unchecked promise, not a real narrowing."
```

```mistakes
- **Assuming a named `: boolean` helper narrows a filter.** It does not; the result keeps the union element type. Annotate the helper's return as `x is T`.
- **Relying on `filter(Boolean)` for the narrow type.** It filters at runtime but leaves the element type as the union. Use an explicit predicate when you need the type.
- **Casting the result with `as number[]`.** That is an unchecked assertion — if the filter is wrong the lie ships. The predicate makes the compiler verify the narrowing through `filter`'s typing.
- **Writing the predicate but forgetting it only narrows what the body proves.** `(x): x is number => x !== null` is honest; `(x): x is number => true` would compile and mislead. Keep body and predicate in step, as with any guard.
```

## Practice

```task
id: pia-generic-guard
title: A reusable guard that compacts an array
goal: |
  Work in `~/lab/type-guards-and-assertions/predicates-in-arrays`. Write `compact.ts` with a generic guard `isPresent<T>(x: T | null): x is T` that returns `x !== null`. Use it to filter `[1, null, 2, null, 3]` typed as `(number | null)[]` down to a `number[]`, then print the sum of the kept values with `reduce`.

  The file must type-check under strict (the reduce only compiles if the filter truly narrowed to `number[]`), and the output must be exactly:

  ```
  6
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/predicates-in-arrays
hints:
  - 'The guard is generic: `function isPresent<T>(x: T | null): x is T`.'
  - 'Filter with `nums.filter(isPresent)` — the predicate narrows the element type.'
  - 'Sum with `kept.reduce((a, b) => a + b, 0)`; this compiles only if `kept` is `number[]`.'
checks:
  - name: The file type-checks under strict
    run: cd /home/learner/lab/type-guards-and-assertions/predicates-in-arrays && tsc --noEmit --strict compact.ts && echo clean
    expect: clean
  - name: The guard narrows and the sum prints
    run: cd /home/learner/lab/type-guards-and-assertions/predicates-in-arrays && node compact.ts
    expect: "6"
  - name: The guard uses an explicit predicate
    run: cd /home/learner/lab/type-guards-and-assertions/predicates-in-arrays && grep -q 'x is T' compact.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/predicates-in-arrays
  cat > compact.ts <<'EOF'
  function isPresent<T>(x: T | null): x is T {
    return x !== null
  }
  const nums: (number | null)[] = [1, null, 2, null, 3]
  const kept = nums.filter(isPresent)
  console.log(kept.reduce((a, b) => a + b, 0))
  EOF
  node compact.ts
```

```task
id: pia-object-predicate
title: Filter objects by a property and keep the narrow type
goal: |
  Still in `~/lab/type-guards-and-assertions/predicates-in-arrays`, write `reach.ts`. Define `type Account = { name: string; email: string | null }` and a guard `hasEmail(a: Account): a is Account & { email: string }` returning `a.email !== null`. Filter an array of two accounts — one with an email, one with `null` — and print the uppercased email of each kept account.

  Because the guard narrows `email` to `string`, `a.email.toUpperCase()` must type-check with no `!` or extra check. The output must be exactly:

  ```
  ADA@X.IO
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/predicates-in-arrays
hints:
  - 'The predicate narrows to an intersection: `a is Account & { email: string }`.'
  - 'After `filter(hasEmail)`, each element''s `email` is a `string`.'
  - 'Use the account `{ name: "ada", email: "ada@x.io" }` so the output matches.'
checks:
  - name: The predicate narrows email to string and the kept email prints uppercased
    run: cd /home/learner/lab/type-guards-and-assertions/predicates-in-arrays && node reach.ts
    expect: ADA@X.IO
  - name: The file type-checks under strict without a non-null assertion
    run: cd /home/learner/lab/type-guards-and-assertions/predicates-in-arrays && tsc --noEmit --strict reach.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/type-guards-and-assertions/predicates-in-arrays
  cat > reach.ts <<'EOF'
  type Account = { name: string; email: string | null }
  function hasEmail(a: Account): a is Account & { email: string } {
    return a.email !== null
  }
  const accounts: Account[] = [
    { name: "ada", email: "ada@x.io" },
    { name: "bo", email: null },
  ]
  const reachable = accounts.filter(hasEmail)
  for (const a of reachable) {
    console.log(a.email.toUpperCase())
  }
  EOF
  node reach.ts
```
