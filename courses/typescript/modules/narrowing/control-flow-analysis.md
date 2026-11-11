---
id: control-flow-analysis
title: Control-flow analysis
summary: "Narrowing is not a one-off trick inside an `if` — it is a running analysis. As the compiler reads your function top to bottom, it keeps a live idea of each variable's type and updates it at every assignment, guard, and branch that exits. Assign a value and the type becomes that value's type; return inside an `if` and the possibility you handled is gone from every line below; test with `&&` and the right side already sees the narrowed type. This lesson watches the compiler track a variable across assignments, prove a narrowed type after an early return, and thread narrowing through an expression — and shows where the tracking resets."
minutes: 24
objectives:
  - "Explain that the compiler tracks a live type for each variable as control flows"
  - "Watch an assignment change the tracked type to the assigned value's type"
  - "See a branch that `return`s narrow every line after it"
  - "Follow narrowing through an `&&` expression"
  - "Know that reassigning to a wider value widens the tracked type again"
sources:
  - title: "TypeScript Handbook: Control flow analysis"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#control-flow-analysis
  - title: "TypeScript Handbook: Using type predicates and assignments"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#assignments
  - title: "MDN: Logical AND"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter that introduces control-flow analysis as the engine under every guard in this module. The section to reread once the individual guards make sense."
  - title: "MDN: if...else"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/if...else
    kind: reference
    note: "The branching statement the analysis walks. Each branch is a separate path the compiler tracks a type along."
---

## The compiler follows assignments

A variable declared `string | number` does not sit at that union forever. The moment you assign it a concrete value, the compiler narrows it to that value's type and lets you use the matching members — then re-narrows when you assign again:

```console runnable
$ mkdir -p ~/lab/narrowing/cfa

$ cd ~/lab/narrowing/cfa

$ cat > reassign.ts <<'EOF'
let value: string | number = "hello"
console.log(value.toUpperCase())
value = 42
console.log(value.toFixed(1))
EOF

$ tsc --noEmit reassign.ts

$ node reassign.ts
HELLO
42.0
```

The file type-checks even though `value.toUpperCase()` and `value.toFixed(1)` could never both be valid for the *declared* type `string | number`. They are valid because the compiler is tracking the **current** type: after `= "hello"` it is `string`, so `toUpperCase()` is fine; after `= 42` it is `number`, so `toFixed(1)` is fine. This running, per-line type is what control-flow analysis maintains. Every guard in this module is just a way of giving that analysis a new fact to fold in.

## A branch that exits narrows the rest

The most useful move is an early `return` (or `throw`, or `continue`, or `break`). When a branch handles one possibility and leaves the function, the compiler knows that possibility cannot reach any later line — so it removes it from the union there, with no `else` needed:

```console runnable
$ cat > width.ts <<'EOF'
function width(x: string | number): number {
  if (typeof x === "number") {
    return x
  }
  return x.length
}
console.log(width(10))
console.log(width("duck"))
EOF

$ tsc --noEmit width.ts

$ node width.ts
10
4
```

The `if` returns for the number case, so on the last line `x` can only be a `string`, and `x.length` is allowed with no second test. You can prove the narrowing to yourself by putting a number-only call where `x` is now a string:

```console runnable
$ cat > width-broken.ts <<'EOF'
function width(x: string | number): number {
  if (typeof x === "number") {
    return x
  }
  return x.toPrecision(2)
}
EOF

$ tsc --noEmit width-broken.ts
width-broken.ts(5,12): error TS2339: Property 'toPrecision' does not exist on type 'string'.
```

The error names `'string'`, not `'string | number'` — direct confirmation that after the number branch returned, the compiler had narrowed `x` to `string` for the rest of the function.

## Narrowing flows through expressions

Control-flow analysis is not confined to statements. Inside a single expression, the right operand of `&&` is only evaluated when the left is truthy, so the compiler narrows across it:

```console runnable
$ cat > first.ts <<'EOF'
function first(s: string | undefined): string {
  return s && s.length > 0 ? s[0] : "?"
}
console.log(first("hello"))
console.log(first(""))
console.log(first(undefined))
EOF

$ tsc --noEmit first.ts

$ node first.ts
h
?
?
```

By the time the analysis reaches `s.length`, the `s &&` on its left has already ruled out `undefined` (and `""`), so `s` is a `string` there and `s.length` and `s[0]` are safe. `"hello"` yields its first character; `""` and `undefined` are falsy and fall to `"?"`. The same threading happens through `||`, `??`, and the two sides of a ternary.

One caution: narrowing is undone when the compiler can no longer be sure the fact still holds. **Reassigning** a variable to a wider value widens its tracked type back to the declaration — that is exactly what the first example relied on. And a `let` that a closure might change, or an object property read again after a function call, can lose its narrowing because the compiler cannot prove nothing altered it in between. When narrowing "disappears", look for an assignment or a call between the guard and the use.

```quiz
id: cfa-assignment
question: "`let v: string | number = \"hi\"`. On the next line, is `v.toUpperCase()` allowed?"
options:
  - text: "Yes — after the assignment the compiler tracks `v` as `string`, so string members are available"
    correct: true
  - "No — `v` is `string | number`, so only shared members work"
  - "No — you must write a `typeof` guard first"
  - "Only if `v` is declared `const`"
explain: "Control-flow analysis narrows `v` to the type of the value you assigned. After `= \"hi\"`, `v` is `string` until the next assignment, so `toUpperCase()` is allowed without a guard."
```

```quiz
id: cfa-early-return
question: "In `function f(x: string | number) { if (typeof x === \"number\") return x; /* here */ }`, what is `x` at `/* here */`?"
options:
  - text: "`string` — the number case returned, so it cannot reach this line"
    correct: true
  - "`string | number`"
  - "`number`"
  - "`never`"
explain: "A branch that returns removes its possibility from every later line. The number case left the function, so only `string` can reach the code after the `if` — no `else` required."
```

```mistakes
- **Expecting narrowing to survive a reassignment.** Writing a wider value back into the variable widens its type again. If you need the narrowed value later, store it in a new `const`.
- **Losing narrowing after a function call.** The compiler may assume a call could change a mutable variable or property, resetting its type. Narrow into a local `const` before the call.
- **Thinking only `if` narrows.** `return`, `throw`, `break`, `continue`, `&&`, `||`, `??`, and ternaries all feed the analysis. An early `throw` narrows the rest of the function just like an early `return`.
- **Reading the declared type instead of the tracked one.** The error message shows what the compiler believes *on that line*, which may be far narrower than the declaration. Trust the message.
```

## Practice

```task
id: cfa-track
title: Track a type across assignments
goal: |
  Work in `~/lab/narrowing/cfa`. Write `track.ts` that declares `let v: string | number = "hi"`, prints `v.toUpperCase()`, then assigns `v = 10` and prints `v.toFixed(2)`. The file must type-check even though the two calls belong to different types — the compiler tracks the current type after each assignment.

  Confirm it type-checks with `tsc --noEmit track.ts`, then run it:

  ```
  HI
  10.00
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/cfa
hints:
  - 'Declare `let v: string | number = "hi"` and call `v.toUpperCase()` before any reassignment.'
  - 'Then `v = 10` makes `v` a `number`, so `v.toFixed(2)` is allowed.'
  - 'No `typeof` guard is needed — the assignment itself narrows the type.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/narrowing/cfa && tsc --noEmit track.ts && echo clean
    expect: clean
  - name: Each call uses the current type
    run: cd /home/learner/lab/narrowing/cfa && node track.ts
    expect: |
      HI
      10.00
solution: |
  cd ~/lab/narrowing/cfa
  cat > track.ts <<'EOF'
  let v: string | number = "hi"
  console.log(v.toUpperCase())
  v = 10
  console.log(v.toFixed(2))
  EOF
  tsc --noEmit track.ts && echo clean
  node track.ts
```

```task
id: cfa-early-return-task
title: Narrow with an early return
goal: |
  Still in `~/lab/narrowing/cfa`, write `width.ts` with a function `width(x: string | number): number` that returns `x` when it is a number and `x.length` when it is a string. Handle the number case first with `if (typeof x === "number") { return x }`, then use `x.length` on the line after — relying on the early return to narrow `x` to `string`, with no `else`.

  Confirm it type-checks, then print `width(10)` and `width("duck")`:

  ```
  10
  4
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/cfa
hints:
  - 'Return the number case first: `if (typeof x === "number") { return x }`.'
  - 'After that `if`, `x` is a `string`, so `return x.length` needs no further check.'
  - 'The point is to use the early return — do not add an `else`.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/cfa && tsc --noEmit width.ts && echo clean
    expect: clean
  - name: Both inputs are measured
    run: cd /home/learner/lab/narrowing/cfa && node width.ts
    expect: |
      10
      4
solution: |
  cd ~/lab/narrowing/cfa
  cat > width.ts <<'EOF'
  function width(x: string | number): number {
    if (typeof x === "number") {
      return x
    }
    return x.length
  }
  console.log(width(10))
  console.log(width("duck"))
  EOF
  tsc --noEmit width.ts && echo clean
  node width.ts
```
