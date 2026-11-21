---
id: exhaustiveness-checks
title: "Exhaustiveness checks"
summary: "An exhaustiveness check uses the assignability rule of `never` to prove at compile time that you handled every case of a union. In the `default` branch of a `switch`, you assign the narrowed value to a variable typed `never`. When someone adds a member to the union, the assignment fails with `TS2322`, and the error names the missing case. This lesson builds the pattern on a discriminated union, sees it catch a missing case and moves it into a reusable `assertNever` helper, which also throws on bad data at runtime."
minutes: 25
objectives:
  - "Build a switch over a discriminated union that handles every case"
  - "Assign the value in the `default` branch to `never` to force exhaustiveness"
  - "See the check fail with `TS2322` when a union member is unhandled"
  - "Move the pattern into a reusable `assertNever` helper"
  - "Explain why the check fires at compile time, not at runtime"
sources:
  - title: "TypeScript Handbook: Narrowing (Exhaustiveness checking)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: Narrowing (Discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The handbook chapter on narrowing. It builds a `getArea` function over a `Shape` union of circles and squares, and then adds a `default` branch that assigns the shape to `never`, the same pattern as this lesson."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The handbook chapter that introduces union types and literal types, the two pieces that a discriminated union is built from."
---

## The problem: a new case that no one handles

A discriminated union is a set of object types that share a literal tag such as `kind`, and [[unions-and-literals]] built them. It is the usual way to model a value that is one of several things in TypeScript. You handle each member in a `switch`, and the compiler narrows `s` to the right member in each `case`. The danger comes later, when someone adds a member to the union and forgets one of the many `switch` statements that handle it. Here the union has gained a `triangle`, and neither function handles it:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/exhaustive

$ cd ~/lab/the-top-and-bottom/exhaustive

$ cat > no-default.ts <<'EOF'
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
  }
}

function log(s: Shape): void {
  switch (s.kind) {
    case "circle":
      console.log("circle", s.r)
      break
    case "square":
      console.log("square", s.side)
      break
  }
}
export { area, log }
EOF

$ tsc --noEmit no-default.ts
no-default.ts(6,26): error TS2366: Function lacks ending return statement and return type does not include 'undefined'.
```

The position `(6,26)` points at the return type `number` of `area`. `TS2366` says that the end of the function can be reached, where it would return `undefined`, which `number` does not allow. So a missing case in a function that returns a value is already caught. `log` gets no error at all, because a `void` function may end without returning, and a `triangle` passes through its `switch` without being logged.

The exhaustiveness check catches the missing case in both kinds of function. It is built from the rule in the never-the-bottom lesson, that nothing is assignable to `never`. This is the pattern on a shape-area function:

```console runnable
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

$ tsc --noEmit area.ts

$ echo "exit $?"
exit 0

$ node area.ts
3.1416
9
```

`tsc` exits with `0`, and `node` prints the two areas. A circle with radius `1` has the area `Math.PI`, which `toFixed(4)` prints as `3.1416`, and a square with side `3` gives `9`. The line that matters is `const _exhaustive: never = s` in the `default` branch. By the time control reaches `default`, every known `kind` has been handled and returned, so the compiler has narrowed `s` to `never`, because no member is left. A `never` is assignable to a `never`, so the file compiles. The `default` branch cannot be reached today, and the compiler agrees by typing `s` as `never` there.

## The check catches the missing case

Now add a `triangle` member to the union of the function with the check, and do not add a `case` for it:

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

The position `(13,13)` points at `_exhaustive`. `triangle` now reaches `default`, because no `case` handled it, so `s` is narrowed to `{ kind: "triangle"; ... }` there and not to `never`. Assigning that to `const _exhaustive: never` is `TS2322`, and the error names the case that you forgot. A case that someone might forget has become a build failure that points at the omission. Add the `triangle` case, and the error goes away.

```quiz
id: exhaust-why-fails
question: "Why does `const _exhaustive: never = s` in the default branch fail to compile when a union member is unhandled?"
options:
  - text: "The unhandled member reaches `default`, so `s` has that member's type there, and only `never` is assignable to `never`"
    correct: true
  - "A variable typed `never` is always a compile error, because no value can be stored in it"
  - "A `default` branch cannot hold a `never` variable, because the branch is reachable"
  - "The `switch` is missing a `break`, because every `case` needs one"
explain: "Each handled case narrows `s` further. If every member is handled, `s` is `never` in `default`, and the assignment is legal. An unhandled member still reaches `default`, so `s` has that member's type, and assigning it to `never` fails with an error that names the missing case."
```

## `assertNever`, the reusable form

Writing `const _exhaustive: never = s` in every `switch` works, but the usual form is a small helper, by convention named `assertNever`. It takes a `never`, throws at runtime and returns `never`, so it fits into the `default` of a function that must return a value:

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

`assertNever` helps in two ways. At compile time, its parameter is `never`, so passing `s` to it is the same assignability check as before. An unhandled member makes `assertNever(s)` the error `TS2345`, which says that the argument is not assignable to the parameter of type `never` and names the member. At runtime, it throws a clear error when a value that the types call impossible arrives anyway. Data from an untyped boundary can do that, because `JSON.parse` returns `any`:

```console runnable
$ cp assert-never.ts bad-data.ts

$ cat >> bad-data.ts <<'EOF'
const raw: Shape = JSON.parse('{ "kind": "hexagon", "side": 2 }')
console.log(area(raw))
EOF

$ tsc --noEmit bad-data.ts

$ echo "exit $?"
exit 0

$ node bad-data.ts
```
```text
16
Error: Unexpected shape: {"kind":"hexagon","side":2}
```

`tsc` exits with `0`, because the annotation `Shape` accepts the `any` from `JSON.parse` without a check. `node` prints `16` from the first call, and then the second call reaches `default` with a `hexagon`. `assertNever` throws, and Node prints the file name with line 6, the `throw` line with a caret, the error shown here and a stack trace through `assertNever` and `area`. With the inline `const _exhaustive: never = s` instead, `area` would return the hexagon object itself as a `number`, and the bug would show up somewhere else. One helper, used in every `switch` over a discriminated union, gives each of them the compile-time check and the runtime error.

```quiz
id: exhaust-assertnever
question: "What does the `never` parameter type of `assertNever(x: never)` buy you?"
options:
  - text: "Only a value that the compiler has narrowed to `never` can be passed, so an unhandled case is a compile error at the call"
    correct: true
  - "Faster code, because the compiler skips checks for a `never` parameter"
  - "Any value can be passed, because `never` behaves like `any` in a parameter"
  - "The argument is converted to a string, because the helper prints it"
explain: "Because only `never` is assignable to `never`, you can call `assertNever(s)` only when `s` has been narrowed to `never`, which means that every case is handled. An unhandled member gives the argument a real type, and the call fails with `TS2345`."
```

## Compile time, not runtime

What makes this pattern valuable is when it fires. The check is not a runtime test that runs only when the bad case happens to arrive. It is a compile-time proof that the bad case cannot arrive through typed code. The error appears as soon as you add the union member, in the editor and before the code runs, and it points at every `switch` that is now incomplete. Without the check, you find the missing case when a production payload hits it. With it, the build fails until every case is handled. Give every `switch` over a discriminated union an `assertNever` default, and the compiler keeps that proof up to date as the union grows.

```mistakes
- **Leaving out the `default` branch.** A function that returns a value still gets `TS2366`, but a `void` function with a missing case compiles, and the case does nothing at runtime. A `default` branch with the `never` assignment catches both.
- **Typing the `default` variable as something other than `never`.** `const _: unknown = s` or `const _: Shape = s` compiles whatever is left over. It must be `never` for the check to work.
- **Treating `assertNever` as only a runtime check.** Its runtime throw is a backup, and the compile-time error is the main value. If you silence the type error, you lose the guarantee that matters.
- **Switching on a value that does not narrow the union.** The `switch` must test the discriminant, such as `s.kind`, or the value of a literal union itself, as in the first task below. A `switch` on a computed value such as `String(s.kind)` narrows nothing, so `s` keeps its full type in `default`, and the assignment fails even when every case is handled.
```

## Practice

```task
id: exhaust-traffic-light
title: An exhaustive switch over a literal union
goal: |
  Work in `~/lab/the-top-and-bottom/exhaustive`. Write `light.ts` with `type Light = "red" | "yellow" | "green"` and a function `next(l: Light): Light` that returns the next light in the cycle red, green, yellow, red. Use a `switch` with a `default` that assigns `l` to `const _exhaustive: never` and returns it. Print `next` of each color, in the order red, green, yellow.

  The check looks for the `never` assignment from `l`, and the output of `node light.ts` must be exactly:

  ```
  green
  yellow
  red
  ```
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/exhaustive
hints:
  - 'In the cases, red returns green, green returns yellow and yellow returns red.'
  - 'In `default`, write `const _exhaustive: never = l`, and then `return _exhaustive`.'
  - 'Print `next("red")`, `next("green")` and `next("yellow")` in that order.'
checks:
  - name: The cycle prints in order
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
  Work in `~/lab/the-top-and-bottom/exhaustive`. Write `event.ts` with the discriminated union `type Ev = { kind: "click"; x: number } | { kind: "key"; code: string } | { kind: "scroll"; dy: number }` and a function `describe(e: Ev): string`. It handles only `click` and `key` in a `switch`, with a `default` that assigns `e` to `const _exhaustive: never`. The compiler rejects the file, because `scroll` is unhandled.

  The check runs `tsc --noEmit event.ts`, and its output must mention `TS2322` and `scroll`.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/exhaustive
hints:
  - 'Give the union three members but write only two `case` branches.'
  - 'In the `default`, write `const _exhaustive: never = e`.'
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
