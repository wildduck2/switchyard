---
id: typeof-vs-runtime-typeof
title: "typeof at type level and at runtime"
summary: "TypeScript spells two different operators the same way. In an expression, `typeof x` is JavaScript's runtime operator: it returns a string like `\"number\"` when the code runs. In a type position, `typeof x` is the type-level operator from the last lesson: it hands back the type of `x` and is erased before runtime. This lesson runs both, shows how position alone decides which one you wrote, and reads the error you get when you apply the type operator to something that is only a type."
minutes: 22
objectives:
  - "Run the runtime `typeof` and see it return a string"
  - "Use the type-level `typeof` in a type position and see it erased"
  - "Decide which operator you wrote from its position alone"
  - "Read `TS2693` when `typeof` is given a type instead of a value"
  - "List the strings the runtime `typeof` can return"
sources:
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
  - title: "TypeScript Handbook: The typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: reference
    note: "The runtime `typeof` earns its keep as a type guard, where a `typeof x === \"string\"` test narrows a union. The module [[narrowing]] is the full story; here you only need that the runtime operator returns a string."
  - title: "MDN: Expressions and operators"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators
    kind: docs
    note: "Where an expression can appear in JavaScript — the positions where the runtime `typeof` lives, as opposed to the type annotations where the type operator lives."
---

## One spelling, two operators

The word `typeof` means two unrelated things in TypeScript, and the only way to tell them apart is **where** you write it:

- In an **expression** — the right side of an assignment, an argument, a condition — `typeof x` is JavaScript's own operator. It runs, and it returns a string.
- In a **type** — after a `:` in an annotation, inside a `type` alias, as a type argument — `typeof x` is the operator from the last lesson. It produces a type and vanishes when the code compiles.

Run a file that uses both and the difference is plain:

```console runnable
$ mkdir -p ~/lab/typeof-and-type-queries

$ cd ~/lab/typeof-and-type-queries

$ cat > both.ts <<'EOF'
const reading = 42

// Runtime typeof: a JavaScript expression that returns a string
const kind = typeof reading
console.log(kind)
console.log(typeof kind)

// Type-level typeof: in a type position, it produces a type
type Reading = typeof reading
const another: Reading = 99
console.log(another)
EOF

$ node both.ts
number
string
99
```

The first `typeof reading` sits on the right of `const kind =`, an expression position, so it is the runtime operator: it returns the string `"number"`, which prints. `typeof kind` is `"string"`, because `kind` holds a string. The third `typeof reading`, after `type Reading =`, is a type position, so it is the type operator: `Reading` is the type of `reading` (which is `number`), and `another` is a `number` that prints `99`. The type-level use left no trace in the output — it was erased.

```quiz
id: tvr-which-position
question: "In `const label = typeof value`, which `typeof` is this?"
options:
  - text: "The runtime operator — it is in an expression, so it returns a string when the code runs"
    correct: true
  - "The type-level operator — it produces a type"
  - "Neither; this is a syntax error"
  - "Both at once, depending on strict mode"
explain: "The right-hand side of an assignment is an expression position, so this is JavaScript's runtime `typeof`. It evaluates at runtime and returns a string such as `\"number\"`. The type operator only appears in type positions."
```

## The runtime operator returns one of a few strings

JavaScript's `typeof` always returns a string, and only ever one of a fixed set: `"string"`, `"number"`, `"boolean"`, `"bigint"`, `"symbol"`, `"undefined"`, `"object"`, or `"function"`. That is its whole job — a coarse, runtime label for a value. It is the tool you reach for to **narrow** a union at runtime, which the module [[narrowing]] covers in depth. It knows nothing about your interfaces or type aliases; `typeof someUser` at runtime is just `"object"`.

The type-level operator is the opposite: it knows everything the compiler knows about a value's type — the exact object shape, the literal, the function signature — and none of it survives to runtime.

## Crossing the streams

Because the two live in different worlds, mixing them up has a clear failure. The type-level `typeof` needs a **value** as its operand. Give it a name that refers only to a type, and the compiler stops you:

```console runnable
$ cat > cross.ts <<'EOF'
type Animal = { legs: number }
type Bad = typeof Animal
EOF

$ tsc --noEmit cross.ts
cross.ts(2,19): error TS2693: 'Animal' only refers to a type, but is being used as a value here.
```

`Animal` is a `type`, so it exists only at compile time and names no value. The type-level `typeof` wanted a value to read the type of, found a type instead, and reported `TS2693`. The fix is to point `typeof` at an actual value — a `const`, a function, a class — not at a type alias or interface. When you already have the type by name, you do not need `typeof` at all; you use the name directly.

```quiz
id: tvr-ts2693
question: "Why does `type Bad = typeof Animal` fail when `Animal` is a type alias?"
options:
  - text: "The type-level `typeof` needs a value operand, and a type alias names no value"
    correct: true
  - "`typeof` cannot appear inside a `type` alias"
  - "`Animal` must be exported before `typeof` can read it"
  - "`typeof` only works on primitives, not object types"
explain: "`typeof` in a type position reads the type of a *value*. A `type` alias is a compile-time name with no runtime value behind it, so there is nothing for `typeof` to query — `TS2693`. Use the type's name directly instead."
```

```mistakes
- **Reaching for `typeof` on a type name.** If you already have a type by name, use the name. `typeof` is for going from a *value* to its type, not from a type to itself.
- **Expecting the runtime `typeof` to know your types.** At runtime `typeof user` is `\"object\"`, never `\"User\"`. Runtime `typeof` has a fixed, tiny vocabulary.
- **Thinking the type-level `typeof` runs.** It is erased at compile time and produces no output. Only the expression-position `typeof` executes.
- **Reading `typeof null` as `\"null\"`.** The runtime operator reports `\"object\"` for `null` — a long-standing quirk unrelated to the type operator.
```

## Practice

```task
id: tvr-run-both
title: Run both operators in one file
goal: |
  Work in `~/lab/typeof-and-type-queries`. Write `two.ts` with a `const score = 7`, then: print the runtime `typeof score`, and declare `type Score = typeof score` with a `const copy: Score = 10` that you also print.

  Running it must print exactly:

  ```
  number
  10
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'The first line is `console.log(typeof score)` — an expression, so the runtime operator.'
  - 'The type use is `type Score = typeof score`, then `const copy: Score = 10`.'
  - 'Print `copy` on the second line.'
checks:
  - name: It prints the runtime string then the typed value
    run: cd /home/learner/lab/typeof-and-type-queries && node two.ts
    expect: |
      number
      10
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > two.ts <<'EOF'
  const score = 7
  console.log(typeof score)
  type Score = typeof score
  const copy: Score = 10
  console.log(copy)
  EOF
  node two.ts
```

```task
id: tvr-catch-2693
title: Catch the type-as-value error
goal: |
  Still in `~/lab/typeof-and-type-queries`, write `oops.ts` with a `type Shape = { sides: number }` and a line `type Wrong = typeof Shape` that wrongly applies the type operator to a type.

  Run `tsc --noEmit oops.ts` and confirm it fails with `TS2693`:

  ```
  oops.ts(2,21): error TS2693: 'Shape' only refers to a type, but is being used as a value here.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Declare `Shape` with `type`, so it is a type with no runtime value.'
  - 'Then `type Wrong = typeof Shape` points `typeof` at that type.'
  - 'The error code is `TS2693`.'
checks:
  - name: Applying typeof to a type reports TS2693
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit oops.ts 2>&1 | grep -q 'TS2693' && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > oops.ts <<'EOF'
  type Shape = { sides: number }
  type Wrong = typeof Shape
  EOF
  tsc --noEmit oops.ts
```
