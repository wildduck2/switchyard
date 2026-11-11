---
id: exhaustiveness-with-never
title: Exhaustiveness with never
summary: "When you `switch` over every case of a union, you want the compiler to tell you the day someone adds a new case and forgets to handle it. The trick is the bottom type `never`: in the `default` branch, assign the switched value to a variable typed `never`. If every case is handled, the value that reaches `default` has type `never` and the assignment compiles; the moment an unhandled case exists, that value is a real type, `never` rejects it, and you get a compile error at exactly the spot that needs a new branch. This lesson builds that pattern and watches it catch a missing case."
minutes: 20
objectives:
  - "Explain why the value reaching `default` has type `never` when every case is handled"
  - "Add an exhaustiveness check by assigning the fallthrough value to `never`"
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
    note: "The chapter this pattern lives in, from `typeof` guards through discriminated unions to the `never` trick. The full context for why a switch over a tagged union narrows to `never` at the end."
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
    kind: reference
    note: "The runtime statement the check is built on. The exhaustiveness guarantee here is a compile-time layer on top of an ordinary `switch`."
---

## Why never shows up in default

Take a union where each member carries a `kind` tag — a **discriminated union**. A `switch` on `shape.kind` narrows `shape` in each case: inside `case "circle"`, `shape` is the circle member. As you handle cases, you remove possibilities. Handle every one, and by the time control reaches `default`, there is nothing left — the type of `shape` there is `never`, the type with no values:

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

`tsc --noEmit` is silent and exits `0`: the file type-checks. The key line is `const _exhaustive: never = shape` in `default`. Because `"circle"` and `"square"` are both handled, `shape` cannot be anything there — its type is `never` — and `never` *is* assignable to `never`, so the assignment compiles. Run it and the real areas come out:

```console runnable
$ node exhaustive.ts
3.141592653589793
9
```

A circle of radius `1` has area π, and a square of side `3` has area `9`. The exhaustiveness line adds no runtime behaviour worth noting — it exists for the compiler.

## The check catches a missing case

Now the payoff. Add a third shape to the union but *forget* to add its `case`. The value that reaches `default` is no longer impossible — it is the new member — so assigning it to `never` fails, and the compiler points at the exact line:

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

`TS2322` is the compiler telling you the truth: the triangle case can reach `default`, so `shape` there is `{ kind: "triangle"; ... }`, and that is not assignable to `never`. The error message even names the member you forgot. The fix is to add `case "triangle":` with its own `return`; once every case is handled again, `shape` narrows back to `never` in `default` and the error clears. This is the whole point — a new variant turns into a *compile error* at the one place that needs attention, instead of a silent wrong answer at runtime. Without the `never` line, the missing case would slip through and `area` would fall off the end of the `switch`, returning `undefined`.

```quiz
id: cf-ex-why
question: "In a `switch` over a discriminated union where every case is handled, what is the type of the value in the `default` branch?"
options:
  - text: "`never` — all members have been narrowed away, so nothing can reach here"
    correct: true
  - "The full union type"
  - "`unknown`"
  - "`undefined`"
explain: "Each handled case removes a member. When all are handled, no member remains for `default`, so the value's type is `never`. Assigning it to a `never` variable then compiles — and stops compiling the moment an unhandled member exists."
```

```quiz
id: cf-ex-error
question: "You add a new member to the union but forget its `case`. What does the `const _exhaustive: never = shape` line do?"
options:
  - text: "Produces a compile error (TS2322) because the new member is not assignable to `never`"
    correct: true
  - "Silently passes; the check only runs at runtime"
  - "Throws at runtime when the new case is hit"
  - "Removes the new member from the union"
explain: "The forgotten case can now reach `default`, so `shape` there is the new member, not `never`. Assigning a real type to a `never` variable is TS2322 — a compile-time nudge to add the missing branch."
```

```mistakes
- **Relying on a plain `default` that returns a fallback.** It hides a missing case instead of flagging it. The `never` assignment turns the omission into a compile error.
- **Putting logic the program needs in the `never` branch.** It should be unreachable at runtime; it is a compile-time guard, not a real code path.
- **Forgetting the union is discriminated.** The check depends on a common literal tag (`kind`) the compiler can narrow on. Without a shared discriminant, `switch` cannot narrow each case.
- **Widening the tag to `string`.** If `kind` is typed `string` rather than a union of literals, every case leaves `string` behind and the check never reaches `never`.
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
  - 'Circle area is `Math.PI * shape.r ** 2`; square area is `shape.side ** 2`.'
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
