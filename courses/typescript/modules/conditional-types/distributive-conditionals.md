---
id: distributive-conditionals
title: "Distributive conditionals"
summary: "When the type you test in a conditional is a bare type parameter and you pass it a union, the conditional does not run once on the whole union. It runs once for each member and joins the results into a union. So `ToArray<string | number>` is `string[] | number[]`, not `(string | number)[]`. This behavior, called *distribution*, is how `Exclude` and `Extract` work, and it is also a trap when you did not want it. This lesson watches a conditional distribute, turns distribution off by wrapping both sides in a one-element tuple and covers two edge cases that surprise most TypeScript users: `never` and `boolean`."
minutes: 26
objectives:
  - "Explain that a conditional over a bare type parameter distributes across a union"
  - "Predict the distributed result, such as `string[] | number[]`"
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
    note: "`Exclude` and `Extract` are each a one-line distributive conditional. After this lesson their definitions are easy to read, and [[utility-types]] puts them to work."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: docs
    note: "How narrowing a union until no members are left produces `never`. A distributive conditional over `never` gives `never` for the same reason: `never` is a union with no members."
---

## One test per member

A conditional whose checked type is a *bare type parameter*, a plain `T` and not `T[]` or `[T]`, behaves differently when `T` is a union. Instead of testing the whole union at once, the compiler splits the union apart, applies the conditional to each member separately and joins the results back into a union. This is called *distribution*.

`ToArray<T>` below wraps a type in an array. Pass it a union:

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

The result is `string[] | number[]`, not `(string | number)[]`. The compiler ran `ToArray` on `string` to get `string[]` and on `number` to get `number[]`, then joined them into a union. The condition `T extends unknown` is always true, because every type is assignable to `unknown`, so this conditional only splits the union. A condition that is always true, written only to make a conditional distribute, is a common pattern.

```quiz
id: dc-result
question: "With `type ToArray<T> = T extends unknown ? T[] : never`, what is `ToArray<string | number>`?"
options:
  - text: "`string[] | number[]`, because the conditional runs on each member and the results are joined into a union"
    correct: true
  - "`(string | number)[]`, because the whole union is wrapped once"
  - "`string[] & number[]`, because the results are intersected"
  - "`unknown[]`, because the condition tests against `unknown`"
explain: "Because `T` is a bare type parameter, the conditional distributes over the union: it produces `string[]` from `string` and `number[]` from `number`, then joins them into `string[] | number[]`."
```

## Turning distribution off

Sometimes you want the union treated as a whole. To get that, stop `T` from being bare: wrap both the checked type and the extends type in a one-element tuple, as in `[T] extends [U]`. A tuple is not a bare type parameter, so the conditional does not distribute, and the union is tested in one piece:

```console runnable
$ cat > wrap.ts <<'EOF'
type ToArray<T> = [T] extends [unknown] ? T[] : never
const xs: ToArray<string | number> = 1
EOF

$ tsc --noEmit wrap.ts
wrap.ts(2,7): error TS2322: Type 'number' is not assignable to type '(string | number)[]'.
```

Now the result is `(string | number)[]`, the whole union wrapped once. The only change was `[T] extends [unknown]` instead of `T extends unknown`. The one-element tuple is the standard way to test a union as a single type without splitting it. Use it whenever distribution would give the wrong answer, which happens most often when you compare a union against another union.

## The never edge case

`never` is the union of zero members. Distribution runs the conditional once for each member, so over `never` it runs zero times, and a union of zero results is `never` again:

```console runnable
$ cat > empty.ts <<'EOF'
type ToArray<T> = T extends unknown ? T[] : never
const xs: ToArray<never> = 1
EOF

$ tsc --noEmit empty.ts
empty.ts(2,7): error TS2322: Type '1' is not assignable to type 'never'.
```

`ToArray<never>` is `never`, not `never[]`. You might expect the true branch to produce `never[]`, but the whole conditional collapsed to `never` because there was nothing to distribute over. When a distributive conditional returns `never` unexpectedly, a `never` argument is the usual cause. To get the true branch even for `never`, switch distribution off with the `[T]` tuple shown above.

## The boolean edge case

`boolean` is a union, `true | false`, so a conditional over a bare `boolean` distributes over both members and joins the answers:

```console runnable
$ cat > bool.ts <<'EOF'
type IsTrue<T> = T extends true ? "y" : "n"
const b: IsTrue<boolean> = 1
EOF

$ tsc --noEmit bool.ts
bool.ts(2,7): error TS2322: Type '1' is not assignable to type '"n" | "y"'.
```

`IsTrue<boolean>` is `"n" | "y"`, not one or the other. The compiler tested `true`, which gave `"y"`, and `false`, which gave `"n"`, and joined the results. If you meant to ask whether the whole type is `true`, distribution gets in the way. Write `[T] extends [true]` to test the whole type at once, and `IsTrue<boolean>` becomes `"n"`.

## Exclude is a distributive conditional

The built-in `Exclude` is a one-line distributive conditional. It keeps each member that is not assignable to `U` and turns the rest into `never`:

```console runnable
$ cat > exclude.ts <<'EOF'
type MyExclude<T, U> = T extends U ? never : T
const r: MyExclude<"a" | "b" | "c", "b"> = "b"
EOF

$ tsc --noEmit exclude.ts
exclude.ts(2,7): error TS2322: Type '"b"' is not assignable to type '"a" | "c"'.
```

`MyExclude<"a" | "b" | "c", "b">` is `"a" | "c"`. Distribution ran the conditional on each member. `"a"` is not assignable to `"b"`, so it stays. `"b"` is, so it becomes `never`, and a `never` member drops out of a union. `"c"` stays. The members that map to `never` disappear, which leaves the filtered union. `Exclude` and `Extract` both work this way, and the-built-in-conditionals lesson reads their definitions.

```mistakes
- **Expecting `(string | number)[]` from a distributive conditional.** A bare `T` splits the union, so you get `string[] | number[]`. Wrap it in `[T]` to keep the union whole.
- **Forgetting that `boolean` is `true | false`.** A conditional over a bare `boolean` runs twice and joins the results. Wrap both sides, as in `[T] extends [true]`, to test `boolean` as one type.
- **Being surprised by `never`.** A distributive conditional over `never` is `never`, because there are no members to distribute over. Neither branch is used.
- **Thinking the condition must do work.** `T extends unknown ? ... : never` has a condition that is always true, and it exists only to make the conditional distribute. The useful transform is in the true branch.
```

## Practice

```task
id: dc-distribute
title: Watch a conditional distribute
goal: |
  Work in `~/lab/conditional-types`. Write `boxes.ts` with a distributive conditional `Boxed<T> = T extends unknown ? { value: T } : never`. Then add a line that stores a number in `Boxed<string | number>` on purpose, so that the error prints the distributed union:

  ```
  const x: Boxed<string | number> = 1
  ```

  Run `tsc --noEmit boxes.ts` and confirm that the expected type is the distributed union `{ value: string; } | { value: number; }`, not a single box over the union.
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The checked type must be a bare `T` so the conditional distributes.'
  - 'Assigning `1` forces the compiler to print the resolved union.'
  - 'Distribution gives one box for each member and joins them into a union.'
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
  Still in `~/lab/conditional-types`, write `whole.ts` with two conditionals that differ only in the tuple wrap: `Dist<T> = T extends unknown ? T[] : never` and `Whole<T> = [T] extends [unknown] ? T[] : never`. Add `const w: Whole<string | number> = 1`, so that the error prints the result without distribution.

  Run `tsc --noEmit whole.ts` and confirm that `Whole<string | number>` resolved to the single array type `(string | number)[]`.
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Wrapping both sides in `[...]` stops `T` from being a bare type parameter.'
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
