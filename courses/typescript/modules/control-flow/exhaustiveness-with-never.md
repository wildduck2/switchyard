---
id: exhaustiveness-with-never
title: Exhaustiveness with never
summary: "When you `switch` over every member of a union, you want the compiler to tell you when someone adds a new member and forgets to handle it. The bottom type `never` does that. In the `default` branch, assign the switched value to a variable typed `never`. If every case is handled, the value that reaches `default` has type `never` and the assignment compiles. If a case is missing, the value has a real type, `never` rejects it, and the compile error points at the spot that needs a new branch. This lesson builds that pattern and watches it catch a missing case."
minutes: 20
objectives:
  - "Explain why the value reaching `default` has type `never` when every case is handled"
  - "Add an exhaustiveness check by assigning the leftover value to `never`"
  - "Read the compile error a new, unhandled case produces"
  - "Prefer a compile-time exhaustiveness check over a silent `default`"
sources:
  - title: "TypeScript Handbook: Exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
  - title: "TypeScript Handbook: Discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter this pattern comes from, which runs from `typeof` guards through discriminated unions to the `never` check. It explains why a switch over a tagged union narrows to `never` at the end."
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
    kind: reference
    note: "The runtime statement the check is built on. The exhaustiveness guarantee here is a compile-time layer on top of an ordinary `switch`."
---

## Why never shows up in default

Take a union where each member carries a `kind` tag. That is a *discriminated union*. A `switch` on `shape.kind` narrows `shape` in each case, so inside `case "circle"`, `shape` is the circle member. Each case you handle removes a possibility. Handle every one, and by the time control reaches `default`, nothing is left. The type of `shape` there is `never`, the type with no values:

```console runnable
$ mkdir -p ~/lab/control-flow/exhaustive

$ cd ~/lab/control-flow/exhaustive

$ cat > exhaustive.ts <<'EOF'
type Shape =
  | { kind: "circle"; r: number }
  | { kind: "square"; side: number }

function area(shape: Shape): number {
  switch (shape.kind) {
    case "circle":
      return Math.PI * shape.r ** 2
    case "square":
      return shape.side ** 2
    default:
      const _exhaustive: never = shape
      return _exhaustive
  }
}
console.log(area({ kind: "circle", r: 1 }))
console.log(area({ kind: "square", side: 3 }))
EOF

$ tsc --noEmit exhaustive.ts
```

```console runnable
$ echo "exit $?"
exit 0
```

`tsc --noEmit` prints nothing and exits `0`, so the file type-checks. The key line is `const _exhaustive: never = shape` in `default`. Because `"circle"` and `"square"` are both handled, `shape` cannot be anything there. Its type is `never`, and `never` is assignable to `never`, so the assignment compiles. Run the file and the areas come out:

```console runnable
$ node exhaustive.ts
3.141592653589793
9
```

A circle of radius `1` has area π, and a square of side `3` has area `9`. The exhaustiveness line does nothing at runtime here, because no value ever reaches that branch. It is there for the compiler.

## The check catches a missing case

Now add a third shape to the union, but forget to add its `case`. The value that reaches `default` is no longer impossible, because it can be the new member, so assigning it to `never` fails and the compiler points at the line:

```console runnable
$ cat > exhaustive-broken.ts <<'EOF'
type Shape =
  | { kind: "circle"; r: number }
  | { kind: "square"; side: number }
  | { kind: "triangle"; base: number; height: number }

function area(shape: Shape): number {
  switch (shape.kind) {
    case "circle":
      return Math.PI * shape.r ** 2
    case "square":
      return shape.side ** 2
    default:
      const _exhaustive: never = shape
      return _exhaustive
  }
}
EOF

$ tsc --noEmit exhaustive-broken.ts
exhaustive-broken.ts(13,13): error TS2322: Type '{ kind: "triangle"; base: number; height: number; }' is not assignable to type 'never'.
```

The triangle can reach `default`, so `shape` there is `{ kind: "triangle"; ... }`, which is not assignable to `never`, hence `TS2322`. The error message names the member you forgot. The fix is to add `case "triangle":` with its own `return`. Once every case is handled again, `shape` narrows back to `never` in `default` and the error clears. So a new variant becomes a compile error at the one place that needs attention, instead of a wrong answer at runtime. Without the `never` line, what happens depends on the rest of the function. A `default` that returns a fallback such as `0` hides the missing case. With no `default` at all, this `area` is still caught, as `TS2366`, because its return type `number` rules out falling off the end of the function. Drop the return type too, and `area` is inferred to return `number | undefined`, so a triangle gets `undefined` at runtime. The `never` line catches the missing case in every version.

```quiz
id: cf-ex-why
question: "In a `switch` over a discriminated union where every case is handled, what is the type of the value in the `default` branch?"
options:
  - text: "`never`, because every member has been narrowed away and nothing is left"
    correct: true
  - "The full union, because the default branch sees every value"
  - "`unknown`, because the compiler cannot tell what is left"
  - "`undefined`, because no case matched the value"
explain: "Each handled case removes a member. When all are handled, no member remains for `default`, so the value's type is `never`. Assigning it to a `never` variable compiles, and it stops compiling as soon as a member goes unhandled."
```

```quiz
id: cf-ex-error
question: "You add a new member to the union but forget its `case`. What does the `const _exhaustive: never = shape` line do?"
options:
  - text: "A compile error, TS2322, because the new member is not assignable to `never`"
    correct: true
  - "Nothing, because the check runs only at runtime"
  - "A runtime error, because the new case reaches the default branch"
  - "It narrows the new member out of the union, so the case is skipped"
explain: "The forgotten case can now reach `default`, so `shape` there is the new member, not `never`. Assigning a real type to a `never` variable is TS2322, and the compiler stops you until you add the missing branch."
```

```mistakes
- **Relying on a plain `default` that returns a fallback.** It hides a missing case instead of flagging it. The `never` assignment turns the omission into a compile error.
- **Putting logic the program needs in the `never` branch.** It should be unreachable. It is a compile-time guard, so the most it should do at runtime is throw, for a value that got past the types, such as bad JSON.
- **Switching on a union with no shared tag.** For a union of objects, the check needs a tag, such as `kind`, that every member declares as a different literal. Without one, a `switch` cannot narrow the object case by case.
- **Widening the tag to `string`.** If `kind` is typed `string` instead of a literal in each member, every case leaves `string` behind and the check never reaches `never`.
```

## Practice

```task
id: cf-ex-area
title: An exhaustive area function
goal: |
  Work in `~/lab/control-flow/exhaustive`. Write `area.ts` with a discriminated union `Shape` of `{ kind: "circle"; r: number }` and `{ kind: "square"; side: number }`, and a function `area(shape: Shape): number` that switches on `shape.kind`, returns `Math.PI * r ** 2` for a circle and `side ** 2` for a square, and in `default` assigns `shape` to a `const _exhaustive: never` and returns it.

  Confirm it type-checks with `tsc --noEmit area.ts`, then print `area({ kind: "circle", r: 2 })` and `area({ kind: "square", side: 5 })`:

  ```
  12.566370614359172
  25
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/exhaustive
hints:
  - 'The exhaustiveness line is `const _exhaustive: never = shape` in the `default` branch.'
  - 'Circle area is `Math.PI * shape.r ** 2`, and square area is `shape.side ** 2`.'
  - 'Each case `return`s, so no `break` is needed.'
checks:
  - name: The function type-checks exhaustively
    run: cd /home/learner/lab/control-flow/exhaustive && tsc --noEmit area.ts && echo clean
    expect: clean
  - name: The areas are computed
    run: cd /home/learner/lab/control-flow/exhaustive && node area.ts
    expect: |
      12.566370614359172
      25
  - name: The default branch assigns to never
    run: cd /home/learner/lab/control-flow/exhaustive && grep -Eq 'never.*=.*shape' area.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/exhaustive
  cat > area.ts <<'EOF'
  type Shape =
    | { kind: "circle"; r: number }
    | { kind: "square"; side: number }

  function area(shape: Shape): number {
    switch (shape.kind) {
      case "circle":
        return Math.PI * shape.r ** 2
      case "square":
        return shape.side ** 2
      default:
        const _exhaustive: never = shape
        return _exhaustive
    }
  }
  console.log(area({ kind: "circle", r: 2 }))
  console.log(area({ kind: "square", side: 5 }))
  EOF
  tsc --noEmit area.ts && echo clean
  node area.ts
```
