---
id: distributive-conditionals
title: "Distributive conditionals"
summary: "When the type you test in a conditional is a bare type parameter and you hand it a union, the conditional does not run once on the whole union — it runs once per member and unions the results. So `ToArray<string | number>` is `string[] | number[]`, not `(string | number)[]`. This behaviour, called distribution, is the engine behind `Exclude` and `Extract`, and it is also a trap when you did not want it. This lesson watches a conditional distribute, turns distribution off by wrapping both sides in a one-tuple, and meets the two edge cases every TypeScript user eventually hits: `never` and `boolean`."
minutes: 26
objectives:
  - "Explain that a conditional over a naked type parameter distributes across a union"
  - "Predict the distributed result, like `string[] | number[]`"
  - "Switch distribution off by wrapping the check in `[T] extends [U]`"
  - "Explain why `ToArray<never>` is `never`"
  - "Explain why a conditional over `boolean` produces two branches"
sources:
  - title: "TypeScript Handbook: Distributive Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#distributive-conditional-types
  - title: "TypeScript Handbook: Unions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Exclude and Extract"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#excludeuniontype-excludedmembers
    kind: reference
    note: "`Exclude` and `Extract` are nothing but a distributive conditional. After this lesson their one-line definitions read as obvious; the module [[utility-types]] is where they are used in anger."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: docs
    note: "Why a union of zero members is `never`, which is exactly what a distributive conditional over `never` produces. The empty-union reading is the key to that edge case."
---

## One test per member

A conditional whose checked type is a **bare type parameter** — just `T`, not `T[]` or `[T]` — behaves specially when `T` is a union. Instead of testing the whole union at once, the compiler splits the union apart, applies the conditional to each member separately, and joins the results back into a union. That splitting is called **distribution**.

Watch it. `ToArray<T>` wraps a type in an array; feed it a union:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > dist.ts <<'EOF'
type ToArray<T> = T extends unknown ? T[] : never
const xs: ToArray<string | number> = 1
EOF

$ tsc --noEmit dist.ts
dist.ts(2,7): error TS2322: Type 'number' is not assignable to type 'string[] | number[]'.
```

The result is `string[] | number[]`, not `(string | number)[]`. The compiler ran `ToArray` on `string` to get `string[]`, ran it on `number` to get `number[]`, and unioned them. The condition `T extends unknown` is always true — `unknown` accepts everything — so this conditional does nothing but *distribute*; its only job is to split the union. That "do-nothing conditional to trigger distribution" is a common idiom.

```quiz
id: dc-result
question: "With `type ToArray<T> = T extends unknown ? T[] : never`, what is `ToArray<string | number>`?"
options:
  - text: "`string[] | number[]` — the conditional runs on each member and the results are unioned"
    correct: true
  - "`(string | number)[]` — the whole union is wrapped once"
  - "`string[] & number[]`"
  - "`unknown[]`"
explain: "Because `T` is a bare type parameter, the conditional distributes over the union: it produces `string[]` from `string` and `number[]` from `number`, then unions them into `string[] | number[]`."
```

## Turning distribution off

Sometimes you want the union treated as a whole. The switch is to stop `T` from being *naked*: wrap both the checked type and the extends type in a one-element tuple, `[T] extends [U]`. A tuple is not a bare type parameter, so distribution does not kick in, and the union is tested in one piece:

```console runnable
$ cat > wrap.ts <<'EOF'
type ToArray<T> = [T] extends [unknown] ? T[] : never
const xs: ToArray<string | number> = 1
EOF

$ tsc --noEmit wrap.ts
wrap.ts(2,7): error TS2322: Type 'number' is not assignable to type '(string | number)[]'.
```

Now the result is `(string | number)[]` — the whole union wrapped once. The only change was `[T] extends [unknown]` instead of `T extends unknown`. The one-tuple is the standard way to say "test this union as a single type, do not split it." Reach for it whenever distribution would give the wrong answer, which happens most often when you are comparing a union against another union.

## The never edge case

`never` is the union of **zero** members. Distribution runs the conditional once per member, so over `never` it runs zero times, and a union of zero results is `never` again:

```console runnable
$ cat > empty.ts <<'EOF'
type ToArray<T> = T extends unknown ? T[] : never
const xs: ToArray<never> = 1
EOF

$ tsc --noEmit empty.ts
empty.ts(2,7): error TS2322: Type '1' is not assignable to type 'never'.
```

`ToArray<never>` is `never`, not `never[]`. This surprises people: you passed `never`, expected the true branch to produce `never[]`, and instead the whole conditional collapsed to `never` because there was nothing to distribute over. When a distributive conditional returns `never` unexpectedly, a `never` argument sneaking in is the usual cause. To force the true branch even for `never`, switch distribution off with the `[T]` tuple as above.

## The boolean edge case

`boolean` is secretly a union — `true | false` — so a conditional over a bare `boolean` distributes into two branches and unions the answers:

```console runnable
$ cat > bool.ts <<'EOF'
type IsTrue<T> = T extends true ? "y" : "n"
const b: IsTrue<boolean> = 1
EOF

$ tsc --noEmit bool.ts
bool.ts(2,7): error TS2322: Type '1' is not assignable to type '"n" | "y"'.
```

`IsTrue<boolean>` is `"n" | "y"`, not one or the other. The compiler tested `true` (giving `"y"`) and `false` (giving `"n"`) and unioned them. If you meant to ask "is this type exactly `boolean`?", distribution defeats you — wrap it in `[T] extends [true]` to test the whole thing at once.

## Exclude is just distribution

The payoff: the built-in `Exclude` is a one-line distributive conditional. It keeps each member that is *not* assignable to `U` and drops the rest to `never`:

```console runnable
$ cat > exclude.ts <<'EOF'
type MyExclude<T, U> = T extends U ? never : T
const r: MyExclude<"a" | "b" | "c", "b"> = "b"
EOF

$ tsc --noEmit exclude.ts
exclude.ts(2,7): error TS2322: Type '"b"' is not assignable to type '"a" | "c"'.
```

`MyExclude<"a" | "b" | "c", "b">` is `"a" | "c"`. Distribution ran the conditional on each member: `"a"` is not `"b"`, so it survives; `"b"` is `"b"`, so it becomes `never` and vanishes from the union (a `never` member drops out automatically); `"c"` survives. The members that map to `never` disappear, leaving the filtered union. That is the whole trick behind `Exclude`, `Extract`, and `NonNullable`, which the fifth lesson looks at directly.

```mistakes
- **Expecting `(string | number)[]` from a distributive conditional.** A bare `T` splits the union: you get `string[] | number[]`. Wrap in `[T]` to keep the union whole.
- **Forgetting that `boolean` is `true | false`.** A conditional over a bare `boolean` runs twice and unions the results. Use `[T] extends [boolean]` to test for `boolean` as one type.
- **Being surprised by `never`.** A distributive conditional over `never` is `never`, because there are no members to distribute over. The true branch never runs.
- **Thinking you need the condition to do work.** `T extends unknown ? ... : never` has a condition that is always true; it exists only to trigger distribution. The useful transform is in the true branch.
```

## Practice

```task
id: dc-distribute
title: Watch a conditional distribute
goal: |
  Work in `~/lab/conditional-types`. Write `boxes.ts` with a distributive conditional `Boxed<T> = T extends unknown ? { value: T } : never`, then a line that deliberately stores a number in `Boxed<string | number>` so the error prints the distributed union:

  ```
  const x: Boxed<string | number> = 1
  ```

  Run `tsc --noEmit boxes.ts` and confirm the expected type is the distributed union `{ value: string; } | { value: number; }`, not a single box over the union.
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The checked type must be a bare `T` so the conditional distributes.'
  - 'Assigning `1` forces the compiler to print the resolved union.'
  - 'Distribution gives one box per member, then unions them.'
checks:
  - name: The conditional distributes into a union of boxes
    run: 'cd /home/learner/lab/conditional-types && tsc --noEmit boxes.ts 2>&1 | grep -q ''{ value: string; } | { value: number; }'' && echo ok'
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > boxes.ts <<'EOF'
  type Boxed<T> = T extends unknown ? { value: T } : never
  const x: Boxed<string | number> = 1
  EOF
  tsc --noEmit boxes.ts
```

```task
id: dc-switch-off
title: Switch distribution off
goal: |
  Still in `~/lab/conditional-types`, write `whole.ts` with two conditionals that differ only in the tuple wrap: `Dist<T> = T extends unknown ? T[] : never` and `Whole<T> = [T] extends [unknown] ? T[] : never`. Add `const w: Whole<string | number> = 1` so the error prints the non-distributed result.

  Run `tsc --noEmit whole.ts` and confirm `Whole<string | number>` resolved to the single wrapped array `(string | number)[]`.
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Wrapping both sides in `[...]` stops `T` being a bare type parameter.'
  - 'A non-distributive conditional tests the union as one type.'
  - 'The expected type in the error is `(string | number)[]`.'
checks:
  - name: The tuple-wrapped conditional does not distribute
    run: cd /home/learner/lab/conditional-types && tsc --noEmit whole.ts 2>&1 | grep -q '(string | number)\[\]' && echo ok
    expect: ok
  - name: It uses the one-tuple to switch distribution off
    run: cd /home/learner/lab/conditional-types && grep -q '\[T\] extends \[unknown\]' whole.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > whole.ts <<'EOF'
  type Dist<T> = T extends unknown ? T[] : never
  type Whole<T> = [T] extends [unknown] ? T[] : never
  const w: Whole<string | number> = 1
  EOF
  tsc --noEmit whole.ts
```
