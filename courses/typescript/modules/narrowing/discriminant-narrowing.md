---
id: discriminant-narrowing
title: Discriminant narrowing
summary: "A discriminated union is a union whose members all share one property holding a different literal in each member. That property is the tag, usually called `kind` or `type`. Testing the tag is the cleanest narrowing there is. Inside `case \"circle\"` the compiler knows the value is the circle member and allows only its fields, and a `switch` over the tag handles every member one branch at a time. This lesson builds a discriminated union and watches the tag narrow each case to one member. It ends with the `never` exhaustiveness check, which turns a forgotten case into a compile error."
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
    note: "The chapter ends on discriminated unions, which all the earlier guards build toward. It is the pattern you will use most when you model real data."
  - title: "TypeScript Handbook: Union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
    kind: reference
    note: "Where unions are introduced. A discriminated union is an ordinary union with one extra rule: every member carries a distinct literal tag."
---

## A tag that tells the members apart

A discriminated union, also called a tagged union, is a union whose members each carry a property set to a different literal. [[unions-and-literals]] introduced the pattern. Here `kind` is the tag, `"circle"` on one member and `"square"` on the other. A `switch` on `s.kind` narrows `s` to one member in each case, so inside `case "circle"` you may read `s.radius`, and inside `case "square"` you may read `s.side`:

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

The file type-checks with no `default` branch and no trailing `return`. The two cases cover every member of the union, so the compiler knows the `switch` is exhaustive and the end of the function is unreachable. It does not demand a fallback. Each case also used only the field its member has, `s.radius` in the circle case and `s.side` in the square case.

## Each case allows only its member's fields

Narrowing by the tag is precise. Inside a case, the value is that one member, so using another member's field is an error. Swap `s.side` into the circle case and the compiler stops you:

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

The error prints the narrowed member, `{ kind: "circle"; radius: number; }`, which shows that inside `case "circle"`, `s` is the circle shape and has no `side`. This precision is why discriminated unions are the usual way to model state, such as a loading, loaded or failed request, a node in a parsed syntax tree or a protocol message. Use a tag when you design the union, and keep `in` or `instanceof` for shapes that were not designed with one.

An `if` chain narrows on the tag as well as a `switch` does, so `if (s.kind === "circle") { ... }` gives the same narrowing inside the branch. A `switch` is the usual choice with more than two members, because it pairs with the exhaustiveness check below.

## Keeping the switch exhaustive

The exhaustive `area` above type-checks today. The risk comes later, when someone adds a `"triangle"` member and forgets its `case`. Because `area` declares a `number` return, the compiler does notice, but only as `TS2366`, which says the function lacks an ending return statement. That error points at the return type, not at the missing member. A function that returns nothing gets no error at all, and its `switch` skips the new member at runtime. The `never` exhaustiveness check covers both cases. Assign the value that reaches `default` to a `never`:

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

With every case handled, the value reaching `default` is `never` and the assignment compiles. Once the unhandled `"triangle"` can reach `default`, `s` there is the triangle member, which is not assignable to `never`. `TS2322` names that member and points at the line that needs a new branch, and it works the same in a function that returns nothing. [[control-flow]] built this pattern step by step in its exhaustiveness lesson. Here it completes narrowing. The tag picks out each member, and `never` proves you handled them all.

```quiz
id: dn-what-is
question: "What makes a union a discriminated union?"
options:
  - text: "Every member shares one property set to a different literal, so the compiler can narrow by testing it"
    correct: true
  - "Every member is an object with the same fields, so any field can be tested"
  - "The members are all classes, so `instanceof` can tell them apart"
  - "The union has exactly two members, so one test splits it"
explain: "A discriminated union, or tagged union, has a common property such as `kind` whose literal value differs in each member. Testing that property narrows the union to one member and allows that member's fields."
```

```quiz
id: dn-no-default
question: "Why does an exhaustive `switch` over a two-member discriminated union type-check with no `default` and no trailing `return`?"
options:
  - text: "Because both members are handled, so the compiler knows the end of the function is unreachable"
    correct: true
  - "Because `switch` statements never need a `return`"
  - "Because the return type is inferred as `undefined`"
  - "Because the compiler skips return checks inside a `switch`"
explain: "When the cases cover every member, control cannot fall past the `switch`, so the compiler does not require a fallback. Add a member without its case and the compiler reports `TS2366`, because the end of the function is reachable again."
```

```mistakes
- **Widening the tag to `string`.** If `kind` is typed `string` instead of a literal, the compiler cannot narrow on it, and the value in `default` never becomes `never`. Keep the tag a literal in every member.
- **Giving two members the same tag value.** Narrowing depends on each tag being different. If two members both use `"circle"`, the `"circle"` case still holds both of them.
- **Relying on a plain `default` fallback.** Returning a default value hides a forgotten case. The `never` assignment turns the omission into a compile error instead.
- **Using `in` or `instanceof` on a union you designed.** When you control the types, a shared tag is clearer. It works with a `switch`, and each case names the member it handles.
```

## Practice

```task
id: dn-area
title: Area from a tagged shape
goal: |
  Work in `~/lab/narrowing/discriminant`. Write `area.ts` with a discriminated union `Shape` of `{ kind: "circle"; radius: number }` and `{ kind: "square"; side: number }` and a function `area(s: Shape): number` that switches on `s.kind`, returning `Math.PI * s.radius ** 2` for a circle and `s.side ** 2` for a square. Handle both cases. No `default` is needed.

  Confirm it type-checks with `tsc --noEmit area.ts`, then print `area({ kind: "circle", radius: 2 }).toFixed(4)` and `area({ kind: "square", side: 3 })`:

  ```
  12.5664
  9
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/discriminant
hints:
  - 'Switch on the tag: `switch (s.kind) { case "circle": ... case "square": ... }`.'
  - 'Inside `case "circle"`, `s.radius` is available, and inside `case "square"`, `s.side` is.'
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
  Still in `~/lab/narrowing/discriminant`, write `report.ts` with a discriminated union `Result` of `{ status: "ok"; value: number }` and `{ status: "error"; message: string }` and a function `report(r: Result): string` that switches on `r.status`, returning `"ok " + r.value` for a success and `"error " + r.message` for a failure. Add a `default` with a `const _exhaustive: never = r` check.

  Confirm it type-checks, then print `report({ status: "ok", value: 7 })` and `report({ status: "error", message: "bad" })`:

  ```
  ok 7
  error bad
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/discriminant
hints:
  - 'Switch on `r.status`. Inside `case "ok"` use `r.value`, and inside `case "error"` use `r.message`.'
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
