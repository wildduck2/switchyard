---
id: discriminated-unions
title: Discriminated unions
summary: "A discriminated union is the single most useful pattern that unions and literal types make possible: a union of object types where every member carries a common field set to a distinct literal — the discriminant, or tag. Switch on that tag and TypeScript narrows the value to exactly one member inside each branch, so you may safely reach for that member's own fields. This is how you model a value that is one of several shapes — a shape that is a circle or a square, a result that is ok or an error, a message of one of several kinds — and have the compiler check that you handle each shape correctly."
minutes: 25
objectives:
  - "Build a union of object types that share a literal discriminant field"
  - "Switch on the discriminant and have the compiler narrow to one member"
  - "Access a member's own fields safely inside its branch"
  - "Read the error when you reach for the wrong member after narrowing"
sources:
  - title: "TypeScript Handbook: Discriminated Unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
resources:
  - title: "TypeScript Handbook: Exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
    kind: docs
    note: "The section right after discriminated unions, showing how a `never` check makes a switch provably complete — the bridge into this module's last lesson."
  - title: "MDN: Math.PI"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Math/PI
    kind: reference
    note: "The constant used in the circle-area branch of the worked example."
---

## A tag the compiler can read

The problem a discriminated union solves: you have a value that is one of several object shapes, and you need to do different things with each. Give every shape a common field — the **discriminant** — typed as a distinct string literal. Then the union of those shapes is one the compiler can take apart:

```console runnable
$ mkdir -p ~/lab/unions-and-literals/discriminated-unions

$ cd ~/lab/unions-and-literals/discriminated-unions

$ cat > area.ts <<'EOF'
type Circle = { kind: "circle"; radius: number }
type Square = { kind: "square"; side: number }
type Shape = Circle | Square
function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return Math.PI * s.radius ** 2
    case "square":
      return s.side ** 2
  }
}
console.log(area({ kind: "circle", radius: 2 }).toFixed(2))
console.log(area({ kind: "square", side: 3 }))
EOF

$ node area.ts
12.57
9
```

`Circle` and `Square` both have a `kind` field, but set to different literals — `"circle"` and `"square"`. `Shape` is their union. Inside `area`, the `switch (s.kind)` reads the discriminant, and here is the magic: in the `case "circle"` branch the compiler knows `s` must be a `Circle`, so `s.radius` is available; in the `case "square"` branch it knows `s` is a `Square`, so `s.side` is available. The literal tag told the compiler which member you hold, and it narrowed the type accordingly. A circle of radius 2 has area `π·4 ≈ 12.57`; a square of side 3 has area `9`.

Only a discriminant makes this work. If the members had no shared literal field, the compiler could not tell them apart, and you would be back to using only what they share. The literal field is the key that unlocks each member's own API.

```quiz
id: du-what-discriminant
question: "What makes a union of object types a *discriminated* union?"
options:
  - text: "Every member has a common field set to a distinct literal type"
    correct: true
  - "Every member has the same number of fields"
  - "The members are all declared with `interface`"
  - "The union has exactly two members"
explain: "A discriminated union is a union whose members share one field — the discriminant — each set to a different literal. Checking that field narrows the value to one member, unlocking its own fields. The field count, the declaration keyword, and the number of members do not matter."
```

## Narrowing unlocks the right fields — and only those

The narrowing is strict, which is the point: inside a branch you may touch only the member you narrowed to. Reach for a field that belongs to a *different* member and the compiler stops you:

```console runnable
$ cat > wrong.ts <<'EOF'
type Circle = { kind: "circle"; radius: number }
type Square = { kind: "square"; side: number }
type Shape = Circle | Square
function area(s: Shape): number {
  if (s.kind === "circle") {
    return s.side
  }
  return 0
}
EOF

$ tsc --noEmit wrong.ts
wrong.ts(6,14): error TS2339: Property 'side' does not exist on type 'Circle'.
```

After `s.kind === "circle"`, the compiler has narrowed `s` to `Circle`, which has `radius` but no `side`. Reading `s.side` there is `TS2339` — the error names the narrowed type, `Circle`, so you can see exactly what the compiler thinks you hold. This is the discriminated union working as designed: it does not merely let you reach the right fields, it actively prevents you reaching the wrong ones. The checking you get is the whole reason to tag the union in the first place. Narrowing in general — `typeof`, `in`, equality, and the tag checks you saw here — is the subject of the module [[narrowing]].

```quiz
id: du-wrong-member
question: "Inside `if (s.kind === \"circle\")`, why is `s.side` an error for the `Circle | Square` union above?"
options:
  - text: "The check narrowed `s` to `Circle`, which has no `side` field"
    correct: true
  - "`side` is a reserved word"
  - "`s.side` needs parentheses"
  - "The union forgot to declare `side`"
explain: "Checking the discriminant `s.kind === \"circle\"` narrows `s` to `Circle`. Only `Square` has `side`, so reading it inside the circle branch is TS2339. The narrowing restricts you to exactly the member you proved you hold."
```

```mistakes
- **A union of shapes with no shared literal tag.** Without a discriminant the compiler cannot tell members apart, and you are stuck with only shared fields. Add a `kind` (or `type`, `tag`) literal to each member.
- **Typing the discriminant as `string` instead of a literal.** `kind: string` defeats the whole mechanism; it must be `kind: "circle"` so each member's tag is distinct.
- **Reaching for another member's field inside a branch.** After narrowing to `Circle`, `s.side` is TS2339. Use only the narrowed member's fields.
- **Forgetting a case.** A missing branch silently skips a member; the next lesson shows how a `never` check turns that into a compile error.
```

## Practice

```task
id: du-build-union
title: Switch on a discriminant
goal: |
  Work in `~/lab/unions-and-literals/discriminated-unions`. Model a payment that is one of two shapes: `type Cash = { kind: "cash"; amount: number }` and `type Card = { kind: "card"; last4: string }`. Union them as `Payment`, then write `describe(p: Payment)` that switches on `kind` and returns `"cash " + p.amount` for cash and `"card ****" + p.last4` for a card.

  Call it with a cash payment of `20` and a card ending `4242`, and print both:

  ```
  cash 20
  card ****4242
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/discriminated-unions
hints:
  - 'Give each member a `kind` literal: `"cash"` and `"card"`.'
  - 'Inside `case "cash"` use `p.amount`; inside `case "card"` use `p.last4`.'
  - 'Print the cash call first.'
checks:
  - name: Each member narrows to its own fields
    run: cd /home/learner/lab/unions-and-literals/discriminated-unions && node pay.ts
    expect: |
      cash 20
      card ****4242
solution: |
  cd ~/lab/unions-and-literals/discriminated-unions
  cat > pay.ts <<'EOF'
  type Cash = { kind: "cash"; amount: number }
  type Card = { kind: "card"; last4: string }
  type Payment = Cash | Card
  function describe(p: Payment): string {
    switch (p.kind) {
      case "cash":
        return "cash " + p.amount
      case "card":
        return "card ****" + p.last4
    }
  }
  console.log(describe({ kind: "cash", amount: 20 }))
  console.log(describe({ kind: "card", last4: "4242" }))
  EOF
  node pay.ts
```

```task
id: du-catch-wrong-field
title: Let narrowing catch the wrong field
goal: |
  Still in `~/lab/unions-and-literals/discriminated-unions`, write `slip.ts` with the same `Cash | Card` union, but inside the `"cash"` branch mistakenly read `p.last4` (a card field). Run `tsc --noEmit slip.ts`, capture the output into `err.txt`, and confirm `TS2339` — the narrowing refusing a field that belongs to the other member.
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/discriminated-unions
hints:
  - 'Reuse the `Cash | Card` union.'
  - 'In the cash branch, return `p.last4` instead of `p.amount`.'
  - 'Capture both streams: `tsc --noEmit slip.ts > err.txt 2>&1`.'
checks:
  - name: The wrong-member access was rejected
    run: cd /home/learner/lab/unions-and-literals/discriminated-unions && grep -q 'TS2339' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/unions-and-literals/discriminated-unions
  cat > slip.ts <<'EOF'
  type Cash = { kind: "cash"; amount: number }
  type Card = { kind: "card"; last4: string }
  type Payment = Cash | Card
  function describe(p: Payment): string {
    if (p.kind === "cash") {
      return p.last4
    }
    return p.last4
  }
  EOF
  tsc --noEmit slip.ts > err.txt 2>&1 || true
  cat err.txt
```
