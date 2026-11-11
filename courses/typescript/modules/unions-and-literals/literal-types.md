---
id: literal-types
title: Literal types
summary: "A literal type is a type with exactly one value — the string type `\"left\"` is inhabited only by the string `\"left\"`, the number type `42` only by `42`, the boolean type `true` only by `true`. On their own they are a curiosity; combined with unions they become one of TypeScript's sharpest tools, letting you say a direction is `\"left\" | \"right\"` and nothing else, a die roll is `1 | 2 | 3 | 4 | 5 | 6`, a flag is `true`. This lesson shows the three literal kinds, how a union of them pins a value to an exact set, and the error you get when you step outside that set."
minutes: 20
objectives:
  - "Write string, number and boolean literal types"
  - "Combine literals into a union to name an exact set of allowed values"
  - "Read the TS2322 error when a value falls outside the set"
  - "See why a literal type is more precise than its primitive"
sources:
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
  - title: "TypeScript Handbook: Boolean literal types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-inference
  - title: "MDN: String primitive"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter that introduces literal types alongside the primitives. Read the 'Literal Types' section for the full picture of why `\"hello\"` can be a type, not just a value."
  - title: "MDN: Boolean"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Boolean
    kind: reference
    note: "The runtime boolean, of which the literal types `true` and `false` are the two single-valued slices."
---

## A type with one value

Every value you write is, in the most precise reading, its own type. The string `"left"` is not merely a `string` — it is specifically `"left"`, a type whose only member is that one string. TypeScript lets you name that type directly. These are **literal types**, and they come in three kinds: string literals, number literals, and the two boolean literals `true` and `false`.

A single literal type is rarely useful alone — a variable typed `"left"` can only ever hold `"left"`, which is the same as a constant. The power comes from putting literals in a **union**, so a value may be any one of a fixed set:

```console runnable
$ mkdir -p ~/lab/unions-and-literals/literal-types

$ cd ~/lab/unions-and-literals/literal-types

$ cat > dice.ts <<'EOF'
type Dice = 1 | 2 | 3 | 4 | 5 | 6
const roll: Dice = 4
console.log(roll)
type On = true
const flag: On = true
console.log(flag)
EOF

$ node dice.ts
4
true
```

`Dice` is a union of six number literals — a value of that type is one of those six numbers and nothing else, not `0`, not `7`, not `3.5`. `On` is the boolean literal `true`, a type that excludes `false` entirely. Each is far more precise than the primitive it comes from: `Dice` is a slice of `number`, `On` a slice of `boolean`. This is how you model a value whose real range is a short, known list.

## Stepping outside the set is an error

The point of pinning a value to a set is that the compiler enforces it. Assign something outside the set and you get `TS2322`:

```console runnable
$ cat > dir.ts <<'EOF'
let dir: "left" | "right"
dir = "left"
console.log(dir)
dir = "up"
EOF

$ tsc --noEmit dir.ts
dir.ts(4,1): error TS2322: Type '"up"' is not assignable to type '"left" | "right"'.
```

`dir` is typed `"left" | "right"`, so `dir = "left"` is fine but `dir = "up"` is rejected: `"up"` is not one of the two allowed literals. The error names the offending value (`"up"`) and the type it violates. Compare this to typing `dir` as plain `string`, which would accept `"up"`, `"banana"`, and every other string — the literal union is what makes a typo a compile error instead of a runtime surprise. You will lean on exactly this later in this module, where a literal field tags each member of a union.

```quiz
id: lt-what-is-literal
question: "What values inhabit the type `\"ready\"`?"
options:
  - text: "Only the string `\"ready\"`"
    correct: true
  - "Any string"
  - "Any truthy string"
  - "The strings `\"ready\"` and `\"Ready\"`"
explain: "A string literal type has exactly one member: the string it names. The type `\"ready\"` is inhabited only by the string `\"ready\"` — not `\"Ready\"`, not any other string. That single-value precision is the whole point."
```

```quiz
id: lt-union-set
question: "A value is typed `1 | 2 | 3`. Which assignment is rejected?"
options:
  - text: "`4`"
    correct: true
  - "`2`"
  - "`1`"
  - "`3`"
explain: "The union `1 | 2 | 3` allows exactly those three number literals. `4` is outside the set, so assigning it is a TS2322 error. The literal union turns the allowed range into something the compiler checks."
```

```mistakes
- **Typing a value as `string` when it is really a short known set.** `status: string` accepts any string; `status: "active" | "archived"` accepts only the two real ones and catches typos.
- **Forgetting number literals and boolean literals exist.** It is not only strings — `1 | 2 | 3` and `true` are literal types too.
- **Expecting case-insensitivity.** `"ready"` does not include `"Ready"`. Literal types match the exact value, character for character.
- **Writing a one-member literal type for a variable.** `let x: "left"` can only ever hold `"left"`; you probably meant a union or a wider type.
```

## Practice

```task
id: lt-signal-set
title: Pin a value to a literal set
goal: |
  Work in `~/lab/unions-and-literals/literal-types`. Write `signal.ts` with a type `Signal = "red" | "amber" | "green"` and a function `describe(s: Signal)` that returns the string `signal: ` followed by the value. Call it with `"red"` and `"green"` and print both:

  ```
  signal: red
  signal: green
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/literal-types
hints:
  - 'Declare `type Signal = "red" | "amber" | "green"`.'
  - 'The function body is `return "signal: " + s`.'
  - 'Print the `"red"` call first.'
checks:
  - name: Both literals pass through the function
    run: cd /home/learner/lab/unions-and-literals/literal-types && node signal.ts
    expect: |
      signal: red
      signal: green
solution: |
  cd ~/lab/unions-and-literals/literal-types
  cat > signal.ts <<'EOF'
  type Signal = "red" | "amber" | "green"
  function describe(s: Signal): string {
    return "signal: " + s
  }
  console.log(describe("red"))
  console.log(describe("green"))
  EOF
  node signal.ts
```

```task
id: lt-reject-outside
title: Reject a value outside the set
goal: |
  Still in `~/lab/unions-and-literals/literal-types`, write `bad.ts` that declares `let level: 1 | 2 | 3` and then assigns `level = 4`. Run `tsc --noEmit bad.ts`, capture the output into `err.txt`, and confirm the compiler reported `TS2322` — the literal union refusing a value outside its set.
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/literal-types
hints:
  - 'Give `level` the type `1 | 2 | 3`, then assign `4` on the next line.'
  - 'Capture both streams: `tsc --noEmit bad.ts > err.txt 2>&1`.'
  - 'tsc exits non-zero on the error; add `|| true` if you chain.'
checks:
  - name: The out-of-set value was rejected
    run: cd /home/learner/lab/unions-and-literals/literal-types && grep -q 'TS2322' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/unions-and-literals/literal-types
  cat > bad.ts <<'EOF'
  let level: 1 | 2 | 3
  level = 2
  level = 4
  EOF
  tsc --noEmit bad.ts > err.txt 2>&1 || true
  cat err.txt
```
