---
id: assignability-rules
title: Assignability rules
summary: "Structural typing says a value fits a type when its shape matches, but \"matches\" means something specific for each kind of type: an object needs at least the target's members, a function may take fewer parameters and must return a compatible type, a value fits a union if it fits any one member, and a literal fits its widened type but not the reverse. This lesson walks those four rules with real compiler output, so you can predict any `is X assignable to Y?` question instead of guessing."
minutes: 25
objectives:
  - "Apply object assignability: the source must have at least the target's members"
  - "Apply function assignability: fewer parameters are fine, the return type must be compatible"
  - "Assign a value to a union when it matches one member, and know why a union does not fit a single member"
  - "Explain that a literal is assignable to its widened type but not the other way"
  - "Match `TS2322` and `TS2345` to the rule each one enforces"
sources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
  - title: "TypeScript Handbook: Everyday Types (unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "The chapter on function types, including why a callback may ignore trailing parameters. The parameter-count rule in this lesson is what lets `array.forEach(x => ...)` work without declaring the index."
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: reference
    note: "Where literal types and widening are introduced. The one-way assignability between a literal and its widened type, shown here, follows directly from what a literal type promises."
---

## Objects: have at least what the target needs

The object rule is the structural rule stated precisely: a source object type is assignable to a target object type when the source has **every member the target requires**, each with an assignable type. Extra members on the source are fine; missing ones are not. You saw this in the previous lesson — `TS2741` is the compiler enforcing exactly this when a member is absent.

The one wrinkle is a **fresh object literal**, which is held to a stricter standard (no extra properties allowed). That exception has its own lesson later; every other object assignment follows the plain "at least what the target needs" rule.

## Functions: fewer parameters, compatible return

A function type is assignable to another when it can stand in for it safely. Two rules make that precise, and the first surprises people: **a function with fewer parameters is assignable to a function type that expects more.**

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/rules

$ cd ~/lab/assignability-and-variance/rules

$ cat > fewer.ts <<'EOF'
type Handler = (value: number, index: number) => void
const log: Handler = (value) => console.log(value)
log(10, 0)
;[1, 2, 3].forEach((n) => console.log(n))
EOF

$ tsc --noEmit fewer.ts

$ node fewer.ts
10
1
2
3
```

`log` ignores the `index` parameter entirely, yet it is a valid `Handler`. This is safe because a caller that passes two arguments does no harm to a function that reads one — the extra argument is simply not used. It is the rule that lets you write `array.forEach(x => ...)` without declaring the `index` and `array` parameters `forEach` passes. A function may always take *fewer* arguments than its type allows; taking *more* than are supplied is what would break.

The second rule is the return type: a function's return type must be assignable to the target's return type. A function that returns a `Dog` can stand in where one returning an `Animal` is expected, because every `Dog` is an `Animal`. That direction — return types vary the same way as the whole function — is covered in depth in the next lesson on variance.

## Unions: fit one member to join, fit every member to leave

A value is assignable **to** a union type when it is assignable to at least one of its members. That is why you can build a `string | number` from either a string or a number:

```console runnable
$ cat > tounion.ts <<'EOF'
type Id = string | number
const a: Id = "abc"
const b: Id = 42
function widen(x: "yes" | "no"): Id {
  return x
}
const parts: Id = widen("yes")
console.log(a, b, parts)
EOF

$ tsc --noEmit tounion.ts

$ node tounion.ts
abc 42 yes
```

Each assignment picks a member the value fits: `"abc"` fits the `string` arm, `42` fits the `number` arm, and the `"yes" | "no"` union returned by `widen` fits because both of its members fit `Id`. Going the other way is where it fails. A value typed `string | number` is **not** assignable to a plain `string`, because it might be a number:

```console runnable
$ cat > fromunion.ts <<'EOF'
function onlyString(s: string): void {
  console.log(s.toUpperCase())
}
const value: string | number = 1
onlyString(value)
EOF

$ tsc --noEmit fromunion.ts
fromunion.ts(5,12): error TS2345: Argument of type 'number' is not assignable to parameter of type 'string'.
```

`TS2345` is the assignability error specific to a function *argument*. The rule reads the opposite way from joining a union: to pass a `string | number` where a `string` is required, **every** member of the union would have to be a `string`, and `number` is not. The compiler names the member that fails. To make this call, you would first narrow `value` to a string — the subject of the earlier narrowing module.

```quiz
id: rules-union-direction
question: "A value is typed `string | number`. Which assignment type-checks?"
options:
  - text: "Assigning it to a variable typed `string | number | boolean`"
    correct: true
  - "Assigning it to a variable typed `string`"
  - "Assigning it to a variable typed `number`"
  - "Passing it to a function that requires a `string` parameter"
explain: "A union is assignable to a *wider* union that includes all its members, so `string | number` fits `string | number | boolean`. It is not assignable to any single member (`string` or `number`) because it could be the other one — that would need narrowing first."
```

## Literals: assignable up, not down

A literal type like `"hello"` is assignable to its widened type `string` — `"hello"` is, after all, a string. The reverse is not true: a `string` is not assignable to `"hello"`, because it could be any other string.

```console runnable
$ cat > literal.ts <<'EOF'
let wide: string = "hello"
const narrow: "hello" = "hello"
wide = narrow
const bad: "hello" = wide
EOF

$ tsc --noEmit literal.ts
literal.ts(4,7): error TS2322: Type 'string' is not assignable to type '"hello"'.
```

`wide = narrow` is fine: the exact value `"hello"` certainly fits the slot "any string." But `const bad: "hello" = wide` is `TS2322`, because `wide` is typed `string` and the compiler cannot promise it holds `"hello"` — it was free to be reassigned to anything. Assignability runs from the **specific** to the **general**, never back down. `TS2322` is the general-purpose assignability error for a plain assignment, the counterpart to `TS2345` for an argument.

```mistakes
- **Expecting a function to need every parameter.** Fewer parameters are always allowed. A `() => void` is a valid `(x: number) => void`. This is a feature, not a loophole — callbacks rely on it.
- **Trying to pass a `string | number` where a `string` is wanted.** The union is only assignable to a single member after you narrow it. Unwidened, it is `TS2345`.
- **Assuming a `string` fits a `"hello"` slot.** Assignability goes specific-to-general. A literal fits its wide type; the wide type does not fit the literal.
- **Confusing `TS2322` and `TS2345`.** They are the same rule in two places: `TS2322` for an assignment (`x = y`, `const x: T = y`), `TS2345` for a function argument. The message wording differs; the check is identical.
```

## Practice

```task
id: rules-fewer-params
title: Stand in with fewer parameters
goal: |
  Work in `~/lab/assignability-and-variance/rules`. Write `cb.ts` with a type `Visitor = (item: string, index: number) => void`, then a `const show: Visitor` whose arrow takes only `item` and prints it. Call `show("a", 0)`, and also use `show` to drive `["x", "y"].forEach(show)`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  a
  x
  y
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/rules
hints:
  - 'The arrow may read only `item` even though `Visitor` declares two parameters.'
  - '`forEach(show)` passes three arguments; `show` ignoring the extras is exactly the rule.'
  - 'Print with `console.log(item)` inside `show`.'
checks:
  - name: The one-parameter function satisfies the two-parameter type
    run: cd /home/learner/lab/assignability-and-variance/rules && tsc --noEmit cb.ts && echo clean
    expect: clean
  - name: Running it prints the direct call and the two iterated items
    run: cd /home/learner/lab/assignability-and-variance/rules && node cb.ts
    expect: |
      a
      x
      y
solution: |
  cd ~/lab/assignability-and-variance/rules
  cat > cb.ts <<'EOF'
  type Visitor = (item: string, index: number) => void
  const show: Visitor = (item) => console.log(item)
  show("a", 0)
  ;["x", "y"].forEach(show)
  EOF
  node cb.ts
```

```task
id: rules-literal-direction
title: Watch assignability run one way
goal: |
  Still in `~/lab/assignability-and-variance/rules`, write `oneway.ts` with a `let label: string = "on"` and a `const mode: "on" | "off" = "on"`. Assign `label = mode` (which is allowed), then add a line `const strict: "on" | "off" = label` that is NOT allowed, and confirm the compiler rejects only the second with `TS2322`.

  Run `tsc --noEmit oneway.ts` and confirm it reports `TS2322`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/rules
hints:
  - 'Assigning the narrow union into the wide `string` is fine.'
  - 'Assigning the wide `string` back into the union is the error.'
  - 'The error is `TS2322`, on the line that assigns `label` into the union type.'
checks:
  - name: The wide-to-narrow assignment is rejected as TS2322
    run: cd /home/learner/lab/assignability-and-variance/rules && tsc --noEmit oneway.ts 2>&1 | grep -q 'TS2322' && echo found
    expect: found
solution: |
  cd ~/lab/assignability-and-variance/rules
  cat > oneway.ts <<'EOF'
  let label: string = "on"
  const mode: "on" | "off" = "on"
  label = mode
  const strict: "on" | "off" = label
  EOF
  tsc --noEmit oneway.ts
```
