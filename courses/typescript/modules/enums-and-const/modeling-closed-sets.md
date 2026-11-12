---
id: modeling-closed-sets
title: "Modeling closed sets"
summary: "This lesson draws the module together: given an enum, a const enum, a union of string literals and an `as const` object — all ways to name a closed set — it lays out which to reach for, then shows the discipline that keeps any of them honest. A closed set is only as safe as the code that handles it, and the danger is a set that grows while an old `switch` quietly stops covering it. The fix is an exhaustiveness check: a `never` assignment in the default branch that the compiler accepts only when every case is handled, and that turns a forgotten case into a compile error the moment the set changes."
minutes: 25
objectives:
  - "Choose among enum, const enum, union literals and `as const` for a closed set"
  - "Default to an `as const` object with a derived union for most cases"
  - "Write an exhaustive `switch` with a `never` check in the default branch"
  - "Turn a forgotten case into a compile error when the set grows"
  - "Explain why `never` is what makes the check work"
sources:
  - title: "TypeScript Handbook: Exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: Enums"
    url: https://www.typescriptlang.org/docs/handbook/enums.html
  - title: "TypeScript Handbook: Literal types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
resources:
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
    kind: docs
    note: "The statement the exhaustiveness check hangs off. The `default` branch is where the `never` assignment goes."
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: reference
    note: "The `never` check works because the compiler narrows the value away case by case. The mechanism of that narrowing is the module [[narrowing]]."
---

## Which tool for a closed set

A closed set is a value that must be one of a fixed, known list — a status, a stage, a direction. This module gave you four ways to model one. Here is the short version of when each fits:

- **Union of string literals** (`"cart" | "paid"`) — the lightest. No runtime object, self-describing values, runs with no compile step. The default when you only need the type.
- **`as const` object** (`{ Cart: "cart", ... } as const` plus a derived union) — when you also want a runtime value: a named set of constants to iterate, reference as `Stage.Cart`, and pass around, with the precise union free from the same declaration. The default when you need both the type and a runtime list.
- **Enum** — when you specifically want the one construct that is both a namespace and a value, and you accept the compile-before-run step and the emitted object. Increasingly a legacy choice.
- **const enum** — only for inlined constants in a `tsc`-compiled program where runtime footprint matters and you never cross a single-file tool.

For most new code the answer is one of the first two, and the `as const` object is the one that scales: it covers everything an enum gave you with none of the baggage, as the *as const objects* lesson showed. Whichever you pick, the type keeps a value *inside* the set. What it cannot do by itself is make sure your **code** handles every member — and that is where sets go wrong.

## The failure a type does not catch

Model a checkout with an `as const` object and dispatch on it:

```console runnable
$ mkdir -p ~/lab/enums-and-const/closed

$ cd ~/lab/enums-and-const/closed

$ cat > stage.ts <<'EOF'
const Stage = {
  Cart: "cart",
  Paid: "paid",
  Shipped: "shipped",
} as const
type Stage = typeof Stage[keyof typeof Stage]

function label(s: Stage): string {
  switch (s) {
    case Stage.Cart:
      return "In cart"
    case Stage.Paid:
      return "Paid, awaiting shipment"
    case Stage.Shipped:
      return "On its way"
    default:
      const _exhaustive: never = s
      return _exhaustive
  }
}

console.log(label("cart"))
console.log(label(Stage.Shipped))
EOF

$ node stage.ts
In cart
On its way
```

It runs, handling all three stages. The interesting line is in the `default` branch: `const _exhaustive: never = s`. Today it type-checks, because by the time control reaches `default`, the compiler has ruled out `"cart"`, `"paid"`, and `"shipped"` — every member — so `s` has been narrowed to `never`, and `never` is assignable to `never`. The assignment is a no-op that passes silently. Confirm the file is clean:

```console runnable
$ tsc --noEmit stage.ts

$ echo "exit $?"
exit 0
```

So far the `never` line looks like dead weight. Its value shows the moment the set grows.

## Growing the set breaks the check

Add a fourth stage to the object — a return — but forget to add a `case` for it. The union grows automatically (that is the `as const` pattern working), so `label` now accepts `"returned"`, and the old `switch` falls straight through to `default` with `s` still equal to `"returned"`:

```console runnable
$ cat > stage-broken.ts <<'EOF'
const Stage = {
  Cart: "cart",
  Paid: "paid",
  Shipped: "shipped",
  Returned: "returned",
} as const
type Stage = typeof Stage[keyof typeof Stage]

function label(s: Stage): string {
  switch (s) {
    case Stage.Cart:
      return "In cart"
    case Stage.Paid:
      return "Paid, awaiting shipment"
    case Stage.Shipped:
      return "On its way"
    default:
      const _exhaustive: never = s
      return _exhaustive
  }
}
EOF

$ tsc --noEmit stage-broken.ts
stage-broken.ts(18,13): error TS2322: Type '"returned"' is not assignable to type 'never'.
```

`TS2322` — and read what it says. In the `default` branch, `s` is now `"returned"`, because that case was never handled and so never narrowed away. Assigning `"returned"` to a `never` variable is an error, and the compiler points right at the line. The forgotten case became a **compile error**, caught before the code ran. Without the `never` line, `label("returned")` would have fallen through `default` and returned `undefined` at runtime, a silent bug. The exhaustiveness check converts "I forgot a case" from a runtime surprise into a red squiggle.

```quiz
id: mcs-never-check
question: "Why does `const _exhaustive: never = s` in a `default` branch catch a missing case?"
options:
  - text: "If every case is handled, `s` narrows to `never` and the assignment is fine; an unhandled member leaves `s` as that member, which is not assignable to `never`"
    correct: true
  - "`never` throws at runtime when reached"
  - "The compiler counts the `case` labels against the union size"
  - "`never` forces the `switch` to have a `default`"
explain: "Exhaustiveness relies on narrowing. Handled cases are removed from `s`'s type, so a complete `switch` narrows it to `never`. A forgotten member survives, and assigning a real value to a `never` variable is `TS2322` — the error that flags the gap."
```

## Why never, and not something else

The check works because `never` is the type with no values — the empty set. Narrowing removes possibilities from a type; handle every member of the union and there are no possibilities left, which is exactly `never`. So "did I handle everything?" becomes "is what remains `never`?", and the compiler answers it for you with an assignment. Any other type in that slot would either accept a leftover member (missing the bug) or reject the empty case (a false alarm). `never` is the one type that is assignable **from** nothing and so passes only when nothing is left. The type itself, and its role as the bottom of the type system, is the subject of [[the-top-and-bottom]]; here it is the tool that keeps a closed set honest.

A note on placement: the `never` assignment goes in the `default` (or the final `else`), the branch reached only when nothing earlier matched. If you return from it, return the `never` value — it is unreachable at runtime, so it never actually runs, but it keeps the function's return type honest.

```mistakes
- **Modelling the set well and handling it carelessly.** A union or `as const` object keeps the value in range; it does not make your `switch` cover every case. Add the `never` check.
- **Omitting the `default` branch.** Without it there is nowhere for the exhaustiveness assignment to live, and a missing case slips through. Always include it with the `never` line.
- **Using a type other than `never` for the check.** `unknown`, `void`, or the union itself all accept a leftover member. Only `never` fails exactly when a case is unhandled.
- **Maintaining the set and the switch as two separate lists by hand.** Derive the union from the data (`typeof OBJ[keyof typeof OBJ]`) so the type grows automatically, and let the `never` check flag the handler that fell behind.
```

## Practice

```task
id: mcs-exhaustive
title: Make a dispatch exhaustive
goal: |
  Work in `~/lab/enums-and-const/closed`. Write `signal.ts` with a `type Signal = "red" | "amber" | "green"` and a function `action(s: Signal): string` that returns `"stop"` for red, `"ready"` for amber, and `"go"` for green, using a `switch` with a `default` branch containing a `const _exhaustive: never = s` check. Print `action("red")` and `action("green")`.

  The file must type-check cleanly, and the output must be exactly:

  ```
  stop
  go
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/closed
hints:
  - 'Handle all three cases, then add a `default` with `const _exhaustive: never = s`.'
  - 'Return the `never` value from the default so the return type stays `string`.'
  - 'With every case handled, `s` narrows to `never` and the check passes.'
checks:
  - name: The dispatch type-checks and runs
    run: cd /home/learner/lab/enums-and-const/closed && tsc --noEmit signal.ts && node signal.ts
    expect: |
      stop
      go
solution: |
  cd ~/lab/enums-and-const/closed
  cat > signal.ts <<'EOF'
  type Signal = "red" | "amber" | "green"
  function action(s: Signal): string {
    switch (s) {
      case "red":
        return "stop"
      case "amber":
        return "ready"
      case "green":
        return "go"
      default:
        const _exhaustive: never = s
        return _exhaustive
    }
  }
  console.log(action("red"))
  console.log(action("green"))
  EOF
  tsc --noEmit signal.ts
  node signal.ts
```

```task
id: mcs-catch-missing
title: Let the check catch a missing case
goal: |
  Still in `~/lab/enums-and-const/closed`, write `grow.ts` that starts from the same `Signal` dispatch but adds a fourth member `"flashing"` to the type — `type Signal = "red" | "amber" | "green" | "flashing"` — while leaving the `switch` with only the three original cases and the `never` default. Type-check it and confirm the compiler reports `TS2322`, because `"flashing"` reaches the `never` assignment unhandled.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/closed
hints:
  - 'Add `"flashing"` to the union but not to the `switch`.'
  - 'The unhandled member survives narrowing and lands in `default`.'
  - 'Run `tsc --noEmit grow.ts 2>&1` and look for `TS2322`.'
checks:
  - name: The unhandled case is a compile error
    run: cd /home/learner/lab/enums-and-const/closed && tsc --noEmit grow.ts 2>&1 | grep -q 'TS2322' && echo flagged
    expect: flagged
solution: |
  cd ~/lab/enums-and-const/closed
  cat > grow.ts <<'EOF'
  type Signal = "red" | "amber" | "green" | "flashing"
  function action(s: Signal): string {
    switch (s) {
      case "red":
        return "stop"
      case "amber":
        return "ready"
      case "green":
        return "go"
      default:
        const _exhaustive: never = s
        return _exhaustive
    }
  }
  EOF
  tsc --noEmit grow.ts
```
