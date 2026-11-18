---
id: assignability-rules
title: Assignability rules
summary: "Structural typing says that a value fits a type when its members match, and each kind of type has its own rule for what a match is. An object needs at least the target's members. A function may take fewer parameters and must return a compatible type. A value fits a union if it fits one member, and a literal fits its widened type but not the reverse. This lesson works through the four rules with real compiler output, so that you can predict whether one type is assignable to another."
minutes: 25
objectives:
  - "Apply object assignability: the source must have at least the target's members"
  - "Apply function assignability, where fewer parameters are allowed and the return type must be compatible"
  - "Assign a value to a union when it matches one member, and know why a union does not fit a single member"
  - "Explain that a literal is assignable to its widened type but not the other way"
  - "Tell `TS2322` for an assignment from `TS2345` for a function argument"
sources:
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
  - title: "TypeScript Handbook: Everyday Types (unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "The handbook chapter on function types, including why a callback may ignore trailing parameters. The parameter-count rule in this lesson lets `array.forEach(x => ...)` work without declaring the index."
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: reference
    note: "The handbook section that introduces literal types and widening. A literal type allows exactly one value, which is why a literal is assignable to its widened type but not the reverse."
---

## Objects: at least what the target needs

The object rule is the structural rule stated precisely. A source object type is assignable to a target object type when the source has every member that the target requires, each with an assignable type. Extra members on the source are allowed, and missing ones are not. Here is one value with an extra member and one with a member of the wrong type:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/rules

$ cd ~/lab/assignability-and-variance/rules

$ cat > objects.ts <<'EOF'
type Target = { id: number; tags: string[] }
const extra = { id: 1, tags: ["a"], owner: "ada" }
const ok: Target = extra
const wrong = { id: "1", tags: ["a"] }
const bad: Target = wrong
EOF

$ tsc --noEmit objects.ts
objects.ts(5,7): error TS2322: Type '{ id: string; tags: string[]; }' is not assignable to type 'Target'.
  Types of property 'id' are incompatible.
    Type 'string' is not assignable to type 'number'.
```

Line 3 compiles. `extra` has an `owner` member that `Target` does not declare, and the extra member is allowed. Line 5 fails, because `wrong` has every member, but its `id` is a `string`. The error works its way into the object. The first line names the two types, the second line names the property, `id`, and the third line names the member types that do not match. A missing member gives `TS2741` instead, as the structural-typing lesson showed.

The exception is a fresh object literal, which may not have extra properties. The fresh-object-literals lesson covers it, and every other object assignment follows the rule above.

## Functions: fewer parameters, compatible return

A function type is assignable to another when it can safely stand in for it. Two rules decide this. The first one surprises many people: a function with fewer parameters is assignable to a function type that expects more.

```console runnable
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

`log` ignores the `index` parameter, yet it is a valid `Handler`. This is safe, because a caller that passes two arguments does no harm to a function that reads one, and the extra argument goes unused. The same rule lets you write `array.forEach(x => ...)` without declaring the `index` and `array` parameters that `forEach` passes. The output shows `10` from the direct call and then each element from the `forEach` callback.

The `;` at the start of line 4 matters in code without semicolons. Without it, the compiler joins line 4 to line 3 and reads `log(10, 0)[1, 2, 3]`, which indexes the result of `log` with the comma expression `1, 2, 3`, whose value is `3`. The first error is then `TS7053: Element implicitly has an 'any' type because expression of type '3' can't be used to index type 'void'`.

The opposite direction fails. A function that declares more parameters than the target type provides could read an argument that never arrives:

```console runnable
$ cat > more.ts <<'EOF'
type Handler = (value: number) => void
const both: Handler = (value: number, index: number) => console.log(value, index)
EOF

$ tsc --noEmit more.ts
more.ts(2,7): error TS2322: Type '(value: number, index: number) => void' is not assignable to type 'Handler'.
  Target signature provides too few arguments. Expected 2 or more, but got 1.
```

A caller of a `Handler` passes one argument, so `index` would be `undefined`. The second line of the error says this in the compiler's terms. The target signature provides one argument, and the function expects at least two.

The second rule is about the return type. A function's return type must be assignable to the target's return type. A function that returns a `Dog` can stand in where a function that returns an `Animal` is expected, because every `Dog` is an `Animal`. The variance-of-functions lesson covers this direction in depth, together with the rule for parameter types.

## Unions in both directions

A value is assignable to a union type when it is assignable to at least one of its members. That is why a `string | number` accepts either a string or a number:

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

Each value fits one member. `"abc"` fits `string`, and `42` fits `number`. A union is assignable when every one of its members fits, so the `"yes" | "no"` that `widen` returns fits `Id`, because both `"yes"` and `"no"` are strings. The program prints all three values. The other direction fails. A value of type `string | number` is not assignable to `string`, because it might be a number:

```console runnable
$ cat > fromunion.ts <<'EOF'
function onlyString(s: string): void {
  console.log(s.toUpperCase())
}
function show(value: string | number): void {
  onlyString(value)
}
EOF

$ tsc --noEmit fromunion.ts
fromunion.ts(5,14): error TS2345: Argument of type 'string | number' is not assignable to parameter of type 'string'.
  Type 'number' is not assignable to type 'string'.
```

`TS2345` is the assignability error for a function argument. To pass a `string | number` where a `string` is required, every member of the union would have to be a `string`, and `number` is not. The first line of the error shows the whole union, and the second line names the member that fails. The example uses a parameter on purpose. A local `const value: string | number = 1` is narrowed to `number` by its initializer, so the error would name `number`, not the union. To make the call, narrow `value` to a string first, as [[narrowing]] shows.

```quiz
id: rules-union-direction
question: "A value is typed `string | number`. Which assignment type-checks?"
options:
  - text: "Assigning it to a variable typed `string | number | boolean`, a wider union that contains both members"
    correct: true
  - "Assigning it to a variable typed `string`, because one of its members is `string`"
  - "Assigning it to a variable typed `number`, because one of its members is `number`"
  - "Passing it to a function that requires a `string` parameter, because arguments are checked more loosely"
explain: "A union is assignable to a wider union that includes all of its members, so `string | number` fits `string | number | boolean`. It is not assignable to `string` or to `number` alone, because it could be the other one. Those assignments need narrowing first."
```

## Literals: from the specific type to the general one

A literal type such as `"hello"` is assignable to its widened type `string`, because `"hello"` is a string. The reverse is not true. A `string` is not assignable to `"hello"`, because it could be any other string.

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

`wide = narrow` compiles, because the value `"hello"` is a string. `const bad: "hello" = wide` fails with `TS2322`, because `wide` has the type `string`. A `let` of type `string` can hold any string, so the compiler cannot know that it holds `"hello"`. Assignability runs from the specific type to the general one, never back. `TS2322` is the general assignability error for an assignment, and `TS2345` is the same check for a function argument.

```mistakes
- **Expecting a function to declare every parameter.** Fewer parameters are always allowed. A `() => void` is a valid `(x: number) => void`. Callbacks rely on this rule, such as the ones that you pass to `forEach`.
- **Passing a `string | number` where a `string` is expected.** The union is assignable to a single member only after you narrow it. Without narrowing, the call fails with `TS2345`.
- **Assuming that a `string` fits the type `"hello"`.** Assignability goes from the specific type to the general one. A literal fits its widened type, but the widened type does not fit the literal.
- **Confusing `TS2322` and `TS2345`.** They are the same check in two places. `TS2322` reports an assignment, such as `x = y` or `const x: T = y`, and `TS2345` reports a function argument. Only the wording of the message differs.
```

## Practice

```task
id: rules-fewer-params
title: Stand in with fewer parameters
goal: |
  Work in `~/lab/assignability-and-variance/rules`. Write `cb.ts` with a type `Visitor = (item: string, index: number) => void` and a constant `show: Visitor` whose arrow function takes only `item` and prints it. Call `show("a", 0)`, and then pass `show` to `["x", "y"].forEach(show)`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  a
  x
  y
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/rules
hints:
  - 'The arrow may read only `item` even though `Visitor` declares two parameters.'
  - '`forEach(show)` passes three arguments, and `show` ignores the extra two, which the rule allows.'
  - 'Print with `console.log(item)` inside `show`.'
  - 'Start the `forEach` line with `;`, because the line above has no semicolon.'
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
  Still in `~/lab/assignability-and-variance/rules`, write `oneway.ts` with a variable `let label: string = "on"` and a constant `const mode: "on" | "off" = "on"`. Assign `label = mode`, which is allowed, and then add a constant `const strict: "on" | "off" = label`, which is not. Run `tsc --noEmit oneway.ts`, and confirm that the compiler rejects only the second assignment, with `TS2322`.

  The check runs `tsc --noEmit oneway.ts`, and its output must mention `TS2322`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/rules
hints:
  - 'Assigning the narrow union to the wide `string` is allowed.'
  - 'Assigning the wide `string` back to the union is the error.'
  - 'The error is `TS2322`, on the line that assigns `label` to the union type.'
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
