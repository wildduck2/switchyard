---
id: discriminant-narrowing
title: Discriminant narrowing
summary: "A discriminated union is a union whose members all share one property holding a distinct literal — a tag, usually called `kind` or `type`. Testing that tag is the cleanest narrowing there is: inside `case \"circle\"` the compiler knows the value is the circle member and unlocks exactly its fields, and a `switch` over the tag handles every member one branch at a time. This lesson builds a discriminated union, watches the tag narrow each case to one member and reject the others' fields, and closes the loop with the `never` exhaustiveness check that turns a forgotten case into a compile error."
minutes: 24
objectives:
  - "Recognize a discriminated union by its shared literal tag"
  - "Narrow to one member by testing the tag with `switch` or `if`"
  - "Use the fields of the narrowed member, and see the others rejected"
  - "Let an exhaustive `switch` type-check with no `default` and no trailing return"
  - "Catch a forgotten case at compile time with a `never` exhaustiveness check"
sources:
  - title: "TypeScript Handbook: Discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter that ends on discriminated unions — the payoff all the earlier guards build toward. The pattern you will reach for most in real modelling."
  - title: "TypeScript Handbook: Union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
    kind: reference
    note: "Where unions are introduced. A discriminated union is an ordinary union with one extra rule: every member carries a distinct literal tag."
---

## A tag that tells the members apart

A **discriminated union** (also called a tagged union) is a union whose members each carry a property set to a distinct literal. Here `kind` is that tag — `"circle"` on one member, `"square"` on the other. A `switch` on `s.kind` narrows `s` to the one member in each case, so inside `case "circle"` you may read `s.radius`, and inside `case "square"` you may read `s.side`:

```console runnable
$ mkdir -p ~/lab/narrowing/discriminant

$ cd ~/lab/narrowing/discriminant

$ cat > area.ts <<'EOF'
type Shape =
  | { kind: "circle"; radius: number }
  | { kind: "square"; side: number }
function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return Math.PI * s.radius ** 2
    case "square":
      return s.side ** 2
  }
}
console.log(area({ kind: "circle", radius: 2 }).toFixed(4))
console.log(area({ kind: "square", side: 3 }))
EOF

$ tsc --noEmit area.ts

$ node area.ts
12.5664
9
```

Two things to notice. The file type-checks with **no `default` branch and no trailing `return`** — because the two cases cover every member of the union, the compiler knows the `switch` is exhaustive and that the end of the function is unreachable, so it does not demand a fallback. And each case used only the field that member has: `s.radius` in the circle case, `s.side` in the square case.

## The tag unlocks only that member's fields

Narrowing by the tag is precise: inside a case, the value is *that* member and nothing else, so reaching for another member's field is an error. Swap `s.side` into the circle case and the compiler stops you:

```console runnable
$ cat > area-wrong.ts <<'EOF'
type Shape =
  | { kind: "circle"; radius: number }
  | { kind: "square"; side: number }
function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return s.side ** 2
    case "square":
      return s.side ** 2
  }
}
EOF

$ tsc --noEmit area-wrong.ts
area-wrong.ts(7,16): error TS2339: Property 'side' does not exist on type '{ kind: "circle"; radius: number; }'.
```

The error even prints the narrowed member — `{ kind: "circle"; radius: number; }` — making it plain that inside `case "circle"`, `s` is exactly the circle shape, which has no `side`. This precision is what makes discriminated unions the backbone of modelling state: a loading/loaded/error union, a parsed AST node, a protocol message. Reach for a tag when you *design* the union; use `in` or `instanceof` only for shapes you did not design to be discriminated.

An `if` chain narrows on the tag just as well as a `switch` — `if (s.kind === "circle") { ... }` gives the same narrowing inside the branch. The `switch` is preferred when there are more than two members, because it pairs naturally with the exhaustiveness check below.

## Keeping the switch exhaustive

The exhaustive `area` above type-checks today. The risk is tomorrow: someone adds a `"triangle"` member and forgets to add its `case`. Without a guard, the `switch` quietly falls through and `area` returns `undefined`. The fix is the `never` exhaustiveness check — assign the value that reaches `default` to a `never`:

```console runnable
$ cat > area-broken.ts <<'EOF'
type Shape =
  | { kind: "circle"; radius: number }
  | { kind: "square"; side: number }
  | { kind: "triangle"; base: number; height: number }
function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return Math.PI * s.radius ** 2
    case "square":
      return s.side ** 2
    default:
      const _exhaustive: never = s
      return _exhaustive
  }
}
EOF

$ tsc --noEmit area-broken.ts
area-broken.ts(12,13): error TS2322: Type '{ kind: "triangle"; base: number; height: number; }' is not assignable to type 'never'.
```

With every case handled, the value reaching `default` is `never` and the assignment compiles; the moment the unhandled `"triangle"` can reach `default`, `s` there is the triangle member, which is not assignable to `never`, and `TS2322` points at the exact line that needs a new branch. This turns "I forgot a case" from a silent runtime bug into a compile error. The [[control-flow]] module's exhaustiveness lesson builds this pattern step by step — here it is the natural close to narrowing: the tag lets you handle each member, and `never` proves you handled them all.

```quiz
id: dn-what-is
question: "What makes a union a *discriminated* union?"
options:
  - text: "Every member shares one property set to a distinct literal — a tag the compiler can switch on"
    correct: true
  - "Every member is an object with the same number of fields"
  - "The members are all classes"
  - "The union has exactly two members"
explain: "A discriminated (tagged) union has a common property — like `kind` — whose literal value differs per member. Testing that property narrows the union to one member, unlocking its fields."
```

```quiz
id: dn-no-default
question: "Why does an exhaustive `switch` over a two-member discriminated union type-check with no `default` and no trailing `return`?"
options:
  - text: "Both members are handled, so the compiler knows the end of the function is unreachable"
    correct: true
  - "`switch` statements never need a `return`"
  - "The return type is inferred as `undefined`"
  - "It does not — the compiler reports a missing return"
explain: "When the cases cover every member, control cannot fall past the `switch`, so the compiler does not require a fallback. Add a member without its case and that guarantee breaks."
```

```mistakes
- **Widening the tag to `string`.** If `kind` is typed `string` instead of a literal union, the compiler cannot narrow on it and the exhaustiveness check never reaches `never`. Keep the tag a union of literals.
- **Giving two members the same tag value.** The whole mechanism depends on each tag being distinct. Two `"circle"` members cannot be told apart.
- **Relying on a plain `default` fallback.** Returning a default value hides a forgotten case. The `never` assignment turns the omission into a compile error instead.
- **Reaching for `in` or `instanceof` on a union you designed.** When you control the types, a shared tag is clearer and gives you the exhaustiveness guarantee that `in`-probing does not.
```

## Practice

```task
id: dn-area
title: Area from a tagged shape
goal: |
  Work in `~/lab/narrowing/discriminant`. Write `area.ts` with a discriminated union `Shape` of `{ kind: "circle"; radius: number }` and `{ kind: "square"; side: number }`, and a function `area(s: Shape): number` that switches on `s.kind`, returning `Math.PI * s.radius ** 2` for a circle and `s.side ** 2` for a square. Handle both cases; no `default` is needed.

  Confirm it type-checks with `tsc --noEmit area.ts`, then print `area({ kind: "circle", radius: 2 }).toFixed(4)` and `area({ kind: "square", side: 3 })`:

  ```
  12.5664
  9
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/discriminant
hints:
  - 'Switch on the tag: `switch (s.kind) { case "circle": ... case "square": ... }`.'
  - 'Inside `case "circle"`, `s.radius` is available; inside `case "square"`, `s.side` is.'
  - 'Both cases `return`, so the exhaustive switch needs no `default`.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/discriminant && tsc --noEmit area.ts && echo clean
    expect: clean
  - name: Both shapes compute correctly
    run: cd /home/learner/lab/narrowing/discriminant && node area.ts
    expect: |
      12.5664
      9
  - name: It switches on the discriminant tag
    run: cd /home/learner/lab/narrowing/discriminant && grep -Eq 'switch .s.kind.' area.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/discriminant
  cat > area.ts <<'EOF'
  type Shape =
    | { kind: "circle"; radius: number }
    | { kind: "square"; side: number }
  function area(s: Shape): number {
    switch (s.kind) {
      case "circle":
        return Math.PI * s.radius ** 2
      case "square":
        return s.side ** 2
    }
  }
  console.log(area({ kind: "circle", radius: 2 }).toFixed(4))
  console.log(area({ kind: "square", side: 3 }))
  EOF
  tsc --noEmit area.ts && echo clean
  node area.ts
```

```task
id: dn-result
title: Report a tagged result
goal: |
  Still in `~/lab/narrowing/discriminant`, write `report.ts` with a discriminated union `Result` of `{ status: "ok"; value: number }` and `{ status: "error"; message: string }`, and a function `report(r: Result): string` that switches on `r.status`, returning `"ok " + r.value` for a success and `"error " + r.message` for a failure. Add a `default` with a `const _exhaustive: never = r` check.

  Confirm it type-checks, then print `report({ status: "ok", value: 7 })` and `report({ status: "error", message: "bad" })`:

  ```
  ok 7
  error bad
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/discriminant
hints:
  - 'Switch on `r.status`; inside `case "ok"` use `r.value`, inside `case "error"` use `r.message`.'
  - 'In `default`, write `const _exhaustive: never = r` then `return _exhaustive`.'
  - 'Build the strings with `"ok " + r.value` and `"error " + r.message`.'
checks:
  - name: The function type-checks exhaustively
    run: cd /home/learner/lab/narrowing/discriminant && tsc --noEmit report.ts && echo clean
    expect: clean
  - name: Both results are reported
    run: cd /home/learner/lab/narrowing/discriminant && node report.ts
    expect: |
      ok 7
      error bad
  - name: It has a never exhaustiveness check
    run: cd /home/learner/lab/narrowing/discriminant && grep -Eq 'never.*=.*r' report.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/discriminant
  cat > report.ts <<'EOF'
  type Result =
    | { status: "ok"; value: number }
    | { status: "error"; message: string }
  function report(r: Result): string {
    switch (r.status) {
      case "ok":
        return "ok " + r.value
      case "error":
        return "error " + r.message
      default:
        const _exhaustive: never = r
        return _exhaustive
    }
  }
  console.log(report({ status: "ok", value: 7 }))
  console.log(report({ status: "error", message: "bad" }))
  EOF
  tsc --noEmit report.ts && echo clean
  node report.ts
```
