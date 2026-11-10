---
id: exhaustiveness-checks
title: "Exhaustiveness checks"
summary: "The exhaustiveness check turns the backwards assignability of `never` into a compile-time guarantee that you handled every case of a union: in the default branch of a switch, assign the narrowed value to a `never` binding, and the day someone adds a new member the assignment fails with `TS2322` naming the case you forgot. This lesson builds the pattern on a discriminated union, watches it catch a missing case, packages it into a reusable `assertNever` helper, and explains why this is the single most valuable use of `never` in everyday code."
minutes: 25
objectives:
  - "Build a switch over a discriminated union that handles every case"
  - "Assign the default branch's value to `never` to force exhaustiveness"
  - "Watch the check fail with `TS2322` when a union member is unhandled"
  - "Package the pattern into a reusable `assertNever` helper"
  - "Explain why the check fires at compile time, not runtime"
sources:
  - title: "TypeScript Handbook: Exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: Discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The full narrowing chapter — discriminated unions and the `never`-in-default exhaustiveness pattern are both covered here, with the shape-area example."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Where unions and literal types are introduced — the `kind`-tagged shape the exhaustiveness check keeps complete."
---

## The problem: a new case that no one handles

A discriminated union — a set of object types sharing a literal `kind` tag — is the backbone of modelling "one of these things" in TypeScript ([[unions-and-literals]] built them). You handle each member in a `switch`, and the compiler narrows `s` to the right member in each `case`. The danger is not today's code; it is six months from now, when someone adds a fourth member to the union and forgets one of the dozen switches that handle it. Nothing warns them, and that branch silently returns `undefined` at runtime.

The exhaustiveness check closes that gap, and it is built entirely from the rule you just learned: nothing is assignable to `never`. Here is the pattern on a shape-area function:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/exhaustive

$ cd ~/lab/the-top-and-bottom/exhaustive

$ cat > area.ts <<'EOF'
type Shape =
  | { kind: "circle"; r: number }
  | { kind: "square"; side: number }

function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return Math.PI * s.r ** 2
    case "square":
      return s.side * s.side
    default:
      const _exhaustive: never = s
      return _exhaustive
  }
}

console.log(area({ kind: "circle", r: 1 }).toFixed(4))
console.log(area({ kind: "square", side: 3 }))
EOF

$ node area.ts
3.1416
9
```

It runs and prints the two areas. The interesting line is `const _exhaustive: never = s` in the `default`. By the time control reaches `default`, every known `kind` has been handled and returned, so the compiler has narrowed `s` down to `never` — there is no member left it could be. Assigning a `never` to a `never` binding is fine, so the file compiles. The default branch is unreachable today, and the compiler agrees it is unreachable by typing `s` as `never` there.

## The check catches the missing case

Now play out the six-months-later scenario. Add a `triangle` member to the union, and do *not* add a `case` for it:

```console runnable
$ cat > area-miss.ts <<'EOF'
type Shape =
  | { kind: "circle"; r: number }
  | { kind: "square"; side: number }
  | { kind: "triangle"; base: number; height: number }

function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return Math.PI * s.r ** 2
    case "square":
      return s.side * s.side
    default:
      const _exhaustive: never = s
      return _exhaustive
  }
}
EOF

$ tsc --noEmit area-miss.ts
area-miss.ts(13,13): error TS2322: Type '{ kind: "triangle"; base: number; height: number; }' is not assignable to type 'never'.
```

There it is. Because `triangle` is now reachable in `default` — nothing handled it — `s` is narrowed only to `{ kind: "triangle"; ... }`, not to `never`. Assigning that to `const _exhaustive: never` is `TS2322`, and the error names the exact case you forgot. The compiler just turned "someone will forget a case someday" into a build failure that points straight at the omission. Add the `triangle` case and the error vanishes.

```quiz
id: exhaust-why-fails
question: "Why does `const _exhaustive: never = s` in the default branch fail to compile when a union member is unhandled?"
options:
  - text: "The unhandled member reaches `default`, so `s` is that member there, not `never` — and nothing but `never` is assignable to `never`"
    correct: true
  - "`never` bindings are always a compile error"
  - "A `default` branch is not allowed with `never`"
  - "The switch is missing a `break`"
explain: "Each handled case narrows `s` away. If every member is handled, `s` is `never` in `default` and the assignment is legal. An unhandled member still reaches `default`, so `s` is that member, and assigning it to `never` fails — naming the missing case."
```

## assertNever: the reusable form

Writing `const _exhaustive: never = s` inline works, but the idiomatic version is a tiny helper, conventionally named `assertNever`. It takes a `never`, throws at runtime, and returns `never` so it slots into the `default` of a function that must return a value:

```console runnable
$ cat > assert-never.ts <<'EOF'
type Shape =
  | { kind: "circle"; r: number }
  | { kind: "square"; side: number }

function assertNever(x: never): never {
  throw new Error("Unexpected shape: " + JSON.stringify(x))
}

function area(s: Shape): number {
  switch (s.kind) {
    case "circle":
      return Math.PI * s.r ** 2
    case "square":
      return s.side * s.side
    default:
      return assertNever(s)
  }
}

console.log(area({ kind: "square", side: 4 }))
EOF

$ node assert-never.ts
16
```

`assertNever` earns its keep two ways at once. At **compile time**, its parameter is `never`, so passing `s` to it is the same assignability check as before — an unhandled member makes `assertNever(s)` a `TS2322`, with the same case-naming error. At **runtime**, if a value the types said was impossible somehow arrives anyway — bad data cast past the type system, a value from an untyped boundary — it throws a loud, specific error instead of silently returning `undefined`. The parameter type gives you the static guarantee; the throw gives you the runtime backstop. One helper, reused in every switch over every discriminated union, keeps all of them exhaustive forever.

```quiz
id: exhaust-assertnever
question: "What does the `never` parameter type of `assertNever(x: never)` buy you?"
options:
  - text: "Only a value the compiler has narrowed to `never` can be passed, so an unhandled case is a compile error at the call site"
    correct: true
  - "It makes the function run faster"
  - "It lets you pass any value, like `any`"
  - "It converts the argument to a string"
explain: "Because nothing but `never` is assignable to `never`, you can only call `assertNever(s)` when `s` has been narrowed to `never` — i.e. every case is handled. An unhandled member makes the argument a real type, and the call fails to compile."
```

## Compile time, not runtime

The thing that makes this pattern worth a lesson is *when* it fires. The check is not a runtime test that runs when the bad case happens to occur with the right input — it is a compile-time proof that the bad case cannot occur at all. The error appears the moment you add the union member, in the editor, before the code runs, pointing at every switch that is now incomplete. That is the difference between "we found the missing case when a production payload hit it" and "the build refused to compile until every case was handled." Pair every discriminated union with an `assertNever` default and the compiler maintains that proof for you as the union grows.

```mistakes
- **Omitting the `default` entirely.** With no `never` assignment, an unhandled case silently returns `undefined` at runtime. The whole point is the `default` branch that cannot compile when a case is missing.
- **Typing the default binding as something other than `never`.** `const _: unknown = s` or `: Shape` compiles no matter what is left over. It must be `never` for the check to bite.
- **Relying on `assertNever` only at runtime.** Its runtime throw is a backstop; the real value is the compile-time `TS2322`. If you disable the type check you lose the guarantee that matters.
- **Forgetting it needs a discriminant.** The switch must narrow on a shared literal tag (`kind`, `type`, `status`). Without a discriminant, the cases do not narrow and `s` is never `never`.
```

## Practice

```task
id: exhaust-traffic-light
title: An exhaustive switch over a literal union
goal: |
  Work in `~/lab/the-top-and-bottom/exhaustive`. Write `light.ts` with `type Light = "red" | "yellow" | "green"` and a function `next(l: Light): Light` that returns the next light in the cycle red to green to yellow to red, using a `switch` with a `default` that assigns `l` to a `const _exhaustive: never` before returning it. Print `next` of each colour.

  The output must be exactly:

  ```
  green
  yellow
  red
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/exhaustive
hints:
  - 'Cases: red returns green, green returns yellow, yellow returns red.'
  - 'In `default`, write `const _exhaustive: never = l` then `return _exhaustive`.'
  - 'Print `next("red")`, `next("green")`, `next("yellow")` in that order.'
checks:
  - name: The cycle prints in order and compiles
    run: cd /home/learner/lab/the-top-and-bottom/exhaustive && node light.ts
    expect: |
      green
      yellow
      red
  - name: The default branch uses a never assignment
    run: cd /home/learner/lab/the-top-and-bottom/exhaustive && grep -qE 'never[[:space:]]*=[[:space:]]*l' light.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/exhaustive
  cat > light.ts <<'EOF'
  type Light = "red" | "yellow" | "green"
  function next(l: Light): Light {
    switch (l) {
      case "red":
        return "green"
      case "green":
        return "yellow"
      case "yellow":
        return "red"
      default:
        const _exhaustive: never = l
        return _exhaustive
    }
  }
  console.log(next("red"))
  console.log(next("green"))
  console.log(next("yellow"))
  EOF
  node light.ts
```

```task
id: exhaust-catches-miss
title: Prove the check catches an unhandled case
goal: |
  Still in `~/lab/the-top-and-bottom/exhaustive`, write `event.ts` with a discriminated union `type Ev = { kind: "click"; x: number } | { kind: "key"; code: string } | { kind: "scroll"; dy: number }` and a function `describe(e: Ev): string` that handles ONLY `click` and `key` in a switch, with a `default` that assigns `e` to `const _exhaustive: never`. Confirm the compiler rejects it with `TS2322` because `scroll` is unhandled.

  Run `tsc --noEmit event.ts` and confirm it reports the error.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/exhaustive
hints:
  - 'Give the union three members but write only two `case` branches.'
  - 'The `default` assigns `e` to `const _exhaustive: never = e`.'
  - 'The leftover `scroll` member makes the assignment `TS2322`.'
checks:
  - name: The unhandled case is caught with TS2322
    run: cd /home/learner/lab/the-top-and-bottom/exhaustive && tsc --noEmit event.ts 2>&1 | grep -q 'TS2322' && echo caught
    expect: caught
  - name: It names the scroll member it could not assign to never
    run: cd /home/learner/lab/the-top-and-bottom/exhaustive && tsc --noEmit event.ts 2>&1 | grep -q 'scroll' && echo named
    expect: named
solution: |
  cd ~/lab/the-top-and-bottom/exhaustive
  cat > event.ts <<'EOF'
  type Ev =
    | { kind: "click"; x: number }
    | { kind: "key"; code: string }
    | { kind: "scroll"; dy: number }
  function describe(e: Ev): string {
    switch (e.kind) {
      case "click":
        return "click at " + e.x
      case "key":
        return "key " + e.code
      default:
        const _exhaustive: never = e
        return _exhaustive
    }
  }
  console.log(describe({ kind: "click", x: 1 }))
  EOF
  tsc --noEmit event.ts
```
