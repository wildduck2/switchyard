---
id: control-flow-analysis
title: Control-flow analysis
summary: "Narrowing is a running analysis, not a single check inside an `if`. As the compiler reads a function from top to bottom, it keeps a current type for each variable and updates it at every assignment, every guard and every branch that exits. Assign a value and the type becomes that value's type. Return inside an `if` and the case you handled is gone from every line below. Test with `&&` and the right side already sees the narrowed type. This lesson follows a variable across assignments, proves a narrowed type after an early return, follows narrowing through an expression and shows where the tracking stops."
minutes: 24
objectives:
  - "Explain that the compiler tracks a live type for each variable as control flows"
  - "Watch an assignment change the tracked type to the assigned value's type"
  - "See a branch that `return`s narrow every line after it"
  - "Follow narrowing through an `&&` expression"
  - "Know where the tracking stops, at a wider assignment or inside a callback"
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
    note: "The chapter that introduces control-flow analysis, the engine under every guard in this module. Reread it once the individual guards make sense."
  - title: "MDN: if...else"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/if...else
    kind: reference
    note: "The branching statement the analysis walks. Each branch is a separate path the compiler tracks a type along."
---

## The compiler follows assignments

A variable declared `string | number` does not keep that union type on every line. When you assign it a value, the compiler narrows it to that value's type and allows the matching members. When you assign again, it narrows again:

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

The file type-checks even though neither `value.toUpperCase()` nor `value.toFixed(1)` is valid on the declared type `string | number`. Both are valid here because the compiler tracks the current type. After `= "hello"` it is `string`, so `toUpperCase()` is fine. After `= 42` it is `number`, so `toFixed(1)` is fine. This per-line type is what control-flow analysis maintains, and every guard in this module gives that analysis a new fact to work with.

## A branch that exits narrows the rest

The most useful form is an early `return`, and `throw`, `continue` and `break` work the same way. When a branch handles one possibility and leaves the function or the loop, the compiler knows that possibility cannot reach any later line, so it removes it from the union there. No `else` is needed:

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

The `if` returns for the number case, so on the last line `x` can only be a `string`, and `x.length` is allowed with no second test. To see the narrowing, put a number-only call where `x` is now a string:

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

The error names `'string'`, not `'string | number'`. That confirms that after the number branch returned, the compiler narrowed `x` to `string` for the rest of the function.

## Narrowing flows through expressions

Control-flow analysis also works inside a single expression. The right operand of `&&` runs only when the left is truthy, so the compiler narrows the right operand by the left:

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

By the time the analysis reaches `s.length`, the `s &&` on its left has ruled out `undefined`, so `s` is a `string` there and `s.length` and `s[0]` are safe. `"hello"` gives its first character, and `""` and `undefined` are falsy and fall to `"?"`. Narrowing passes through `||`, `??` and the two branches of a ternary the same way.

## Where the tracking stops

Assigning a new value replaces the tracked type with the type of that value, which is what the first example relied on. Assign a value whose type is the whole union, and the variable is the whole union again.

Narrowing also stops at a callback. A function you create inside the guarded branch, such as the arrow passed to `setTimeout`, may run later, after the value has changed. So inside it, a narrowed property is back to its declared type:

```console runnable
$ cat > later-broken.ts <<'EOF'
type User = { nick: string | undefined }
function later(u: User): void {
  if (u.nick) {
    console.log(u.nick.toUpperCase())
    setTimeout(() => console.log(u.nick.length), 0)
  }
}
EOF

$ tsc --noEmit later-broken.ts
later-broken.ts(5,34): error TS18048: 'u.nick' is possibly 'undefined'.
```

Inside the `if`, `u.nick.toUpperCase()` is accepted. Inside the arrow, the same property is `TS18048`, because by the time the timer fires, other code may have set `u.nick` to `undefined`. A `let` variable or a parameter that is assigned again after the callback is created loses its narrowing the same way. The fix is to copy the value into a `const`. A `const` never changes, so its narrowing holds inside the callback too:

```console runnable
$ cat > later.ts <<'EOF'
type User = { nick: string | undefined }
function later(u: User): void {
  const nick = u.nick
  if (nick) {
    console.log(nick.toUpperCase())
    setTimeout(() => console.log(nick.length), 0)
  }
}
later({ nick: "duck" })
EOF

$ tsc --noEmit later.ts

$ node later.ts
DUCK
4
```

A plain function call between the guard and the use does not reset narrowing. The compiler assumes the call leaves your values alone, because it cannot check what every function does, and dropping every narrowing after each call would make guards close to useless. When narrowing seems to disappear, look for an assignment between the guard and the use, or a callback around the use.

```quiz
id: cfa-assignment
question: "`let v: string | number = \"hi\"`. On the next line, is `v.toUpperCase()` allowed?"
options:
  - text: "Yes, because after the assignment the compiler tracks `v` as `string`, so string members are available"
    correct: true
  - "No, because `v` is `string | number`, so only shared members work"
  - "No, because a `typeof` guard must come first"
  - "Only if `v` is declared `const`, because a `let` keeps its declared type"
explain: "Control-flow analysis narrows `v` to the type of the value you assigned. After `= \"hi\"`, `v` is `string` until the next assignment, so `toUpperCase()` is allowed without a guard."
```

```quiz
id: cfa-early-return
question: "In `function f(x: string | number) { if (typeof x === \"number\") return x; /* here */ }`, what is `x` at `/* here */`?"
options:
  - text: "`string`, because the number case returned and cannot reach this line"
    correct: true
  - "`string | number`, because an `if` without an `else` does not narrow"
  - "`number`, because the guard tested for `number`"
  - "`never`, because both cases were handled"
explain: "A branch that returns removes its possibility from every later line. The number case left the function, so only `string` can reach the code after the `if`, with no `else` required."
```

```mistakes
- **Expecting narrowing to survive a reassignment.** Writing a wider value back into the variable widens its type again. If you need the narrowed value later, store it in a new `const`.
- **Losing narrowing inside a callback.** A narrowed property, or a `let` or parameter assigned again later, is back to its declared type inside a callback, because the callback may run after the value changed. Copy it into a local `const` first. A plain function call does not reset narrowing.
- **Thinking only `if` narrows.** `return`, `throw`, `break`, `continue`, `&&`, `||`, `??` and ternaries all feed the analysis. An early `throw` narrows the rest of the function the same way as an early `return`.
- **Reading the declared type instead of the tracked one.** The error message shows the type the compiler holds on that line, which may be much narrower than the declaration. Trust the message.
```

## Practice

```task
id: cfa-track
title: Track a type across assignments
goal: |
  Work in `~/lab/narrowing/cfa`. Write `track.ts` that declares `let v: string | number = "hi"`, prints `v.toUpperCase()`, then assigns `v = 10` and prints `v.toFixed(2)`. The file must type-check even though the two calls belong to different types, because the compiler tracks the current type after each assignment.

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
  - 'No `typeof` guard is needed, because the assignment itself narrows the type.'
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
  Still in `~/lab/narrowing/cfa`, write `width.ts` with a function `width(x: string | number): number` that returns `x` when it is a number and `x.length` when it is a string. Handle the number case first with `if (typeof x === "number") { return x }`. Then use `x.length` on the line after, with no `else`, and let the early return narrow `x` to `string`.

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
  - 'Use the early return and do not add an `else`.'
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
