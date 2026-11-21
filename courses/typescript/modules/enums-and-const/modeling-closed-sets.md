---
id: modeling-closed-sets
title: "Modeling closed sets"
summary: "This lesson draws the module together. It compares the four ways to name a closed set, an enum, a const enum, a union of string literals and an `as const` object, and says when each fits. A closed set is only as safe as the code that handles it, and the danger is a set that grows while an old `switch` stops covering it. The fix is an exhaustiveness check, a `never` assignment in the `default` branch that turns a forgotten case into a compile error as soon as the set changes."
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
    note: "The `never` check works because the compiler narrows the value away case by case. The mechanism of that narrowing is [[narrowing]]."
---

## Which tool for a closed set

A closed set is a value that must be one of a fixed, known list, such as a status, a stage or a direction. This module gave you four ways to model one, and each fits a different need:

- A union of string literals, such as `"cart" | "paid"`, is the lightest. It has no runtime object, its values describe themselves, and the file runs with no compile step. It is the default when you only need the type.
- An `as const` object, such as `{ Cart: "cart", ... } as const` with a derived union, adds a runtime value. You get named constants to iterate, reference as `Stage.Cart` and pass around, and the precise union comes from the same declaration. It is the default when you need both the type and a runtime list.
- An enum fits when you want TypeScript's own construct that is both a type and a value, and you accept the compile step and the emitted object. Many projects now avoid enums, and `erasableSyntaxOnly` rules them out.
- A const enum fits only inlined constants in a program compiled by `tsc` alone, where the runtime footprint matters and no single-file tool is involved.

For most new code the answer is one of the first two. The `as const` object covers what an enum gave you without its costs, as the as const objects lesson showed. Whichever you pick, the type keeps a value inside the set. It cannot make sure your code handles every member, and that is where closed sets go wrong.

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

It runs and handles all three stages. The line to watch is in the `default` branch, `const _exhaustive: never = s`. It type-checks today. By the time control reaches `default`, the compiler has ruled out `"cart"`, `"paid"` and `"shipped"`, every member, so `s` has been narrowed to `never`, and `never` is assignable to `never`. Confirm the file is clean:

```console runnable
$ tsc --noEmit stage.ts

$ echo "exit $?"
exit 0
```

So far the `never` line does nothing visible. It pays off when the set grows.

## Growing the set breaks the check

Add a fourth stage, `Returned`, to the object but forget to add a `case` for it. The derived union grows with the object, so `label` now accepts `"returned"`, and the old `switch` falls through to `default` with `s` still equal to `"returned"`:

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

`TS2322` says that in the `default` branch `s` is now `"returned"`, because that case was never handled and so never narrowed away. Assigning `"returned"` to a `never` variable is an error, and the compiler points at that line. The forgotten case became a compile error before the code ran, and the message names the missing member. Without the `default` branch, this function would still fail with `TS2366`, because its declared return type `string` does not allow falling off the end, as [[control-flow]] showed. A `switch` in a function that returns `void` has no such backstop, and there the `never` check is what catches the missing case.

```quiz
id: mcs-never-check
question: "Why does `const _exhaustive: never = s` in a `default` branch catch a missing case?"
options:
  - text: "Because a complete `switch` narrows `s` to `never`, while an unhandled member stays in `s` and cannot be assigned to `never`"
    correct: true
  - "Because a `never` variable throws at runtime when it is reached"
  - "Because the compiler counts the `case` labels against the size of the union"
  - "Because `never` forces the `switch` to have a `default` branch"
explain: "Exhaustiveness relies on narrowing. Handled cases are removed from `s`'s type, so a complete `switch` narrows it to `never`. A forgotten member survives, and assigning a real value to a `never` variable is `TS2322`, the error that flags the gap."
```

## Why never, and not something else

The check works because `never` is the type with no values, the empty set. Narrowing removes possibilities from a type. Handle every member of the union and none are left, which is `never`. So the question "did I handle everything?" becomes "is what remains `never`?", and the compiler answers it through the assignment. A wider type in that slot, such as `unknown` or the union itself, would accept the leftover member and miss the bug. No value can be assigned to `never`, so the assignment passes only when nothing is left, whatever the union holds. [[the-top-and-bottom]] covers `never` itself and its place as the bottom of the type system.

The `never` assignment goes in the `default` branch, or in the final `else` of an `if` chain, the branch reached only when nothing earlier matched. If the function returns a value, return the `never` variable from that branch. When the types are right the branch never runs, and returning a `never` value satisfies any declared return type.

```mistakes
- **Modelling the set well and handling it carelessly.** A union or an `as const` object keeps the value in range, but it does not make your `switch` cover every case. Add the `never` check.
- **Omitting the `default` branch.** Without it there is nowhere for the exhaustiveness assignment to live. A function with a declared return type still gets `TS2366` for a missing case, but a `switch` in a `void` function says nothing. Include the `default` with the `never` line.
- **Using a type other than `never` for the check.** `unknown` or the union itself accepts any leftover member, so the check never fires. `never` accepts no value at all, so it fails for every unhandled case.
- **Keeping the set and its type as two lists by hand.** Derive the union from the data with `typeof OBJ[keyof typeof OBJ]` so the type grows with the object, and let the `never` check flag any `switch` that fell behind.
```

## Practice

```task
id: mcs-exhaustive
title: Make a dispatch exhaustive
goal: |
  Work in `~/lab/enums-and-const/closed`. Write `signal.ts` with a `type Signal = "red" | "amber" | "green"` and a function `action(s: Signal): string` that returns `"stop"` for red, `"ready"` for amber and `"go"` for green. Use a `switch` with a `default` branch containing a `const _exhaustive: never = s` check. Print `action("red")` and `action("green")`.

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
  Still in `~/lab/enums-and-const/closed`, write `grow.ts` from the same `Signal` dispatch, but add a fourth member to the type, `type Signal = "red" | "amber" | "green" | "flashing"`. Leave the `switch` with only the three original cases and the `never` default. Type-check it and confirm the compiler reports `TS2322`, because `"flashing"` reaches the `never` assignment unhandled.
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
