---
id: ternary-and-short-circuits
title: The ternary and short-circuits
summary: "Two tools pick a value or run code without a full `if`. The conditional (ternary) operator `cond ? a : b` is an *expression* — it evaluates to one of two values, so you can assign its result, unlike an `if` statement. And because `&&` and `||` short-circuit — stopping as soon as the answer is settled — they double as control flow: `cond && doThing()` runs the right side only when the left is truthy. This lesson uses both, and draws the line between an expression you can assign and a statement you cannot."
minutes: 15
objectives:
  - "Choose a value with the ternary `cond ? a : b` and assign the result"
  - "Chain ternaries for a few cases, and know when it hurts readability"
  - "Use `&&` and `||` short-circuiting to run code conditionally"
  - "Tell an expression (has a value) from a statement (does not)"
sources:
  - title: "MDN: Conditional (ternary) operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Conditional_operator
  - title: "MDN: Logical AND (&&)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND
  - title: "MDN: Logical OR (||)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_OR
resources:
  - title: "MDN: Expressions and operators"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Expressions_and_operators
    kind: docs
    note: "The guide that frames the distinction this lesson turns on — an expression produces a value, a statement performs an action. Why the ternary can be assigned and an `if` cannot."
  - title: "MDN: Short-circuit evaluation"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND#short-circuit_evaluation
    kind: reference
    note: "The exact rule that `&&` stops at the first falsy operand and `||` at the first truthy one, never evaluating the rest. The mechanism behind guard expressions."
---

## The ternary is an expression

An `if` is a *statement*: it performs an action but has no value, so you cannot assign it. The conditional operator `cond ? whenTrue : whenFalse` is an *expression*: it evaluates to one of its two sides, and that value can be assigned, returned or passed along:

```console runnable
$ mkdir -p ~/lab/control-flow/choose

$ cd ~/lab/control-flow/choose

$ cat > ternary.ts <<'EOF'
const age = 20
const status = age >= 18 ? "adult" : "minor"
console.log(status)
const n = 0
console.log(n === 0 ? "zero" : n > 0 ? "positive" : "negative")
EOF

$ node ternary.ts
adult
zero
```

`age >= 18 ? "adult" : "minor"` produces `"adult"` because the condition is true, and that value is assigned to `status` in one line. The second example *chains* ternaries: `n === 0 ? "zero" : (n > 0 ? "positive" : "negative")` reads as "zero, else positive, else negative," and for `n = 0` it stops at `"zero"`. A short chain like this is fine; stack four or five and it becomes a wall no one can read — reach for an `if`/`else if` ladder or a `switch` then. The ternary earns its place when you need a *value* out of a two- or three-way choice.

## && and || as control flow

Because `&&` and `||` **short-circuit**, they are not only logic — they are a compact way to run code conditionally. `&&` evaluates its right side only if the left is truthy; `||` evaluates the right only if the left is falsy. So the right side's work — including a function call with a side effect — happens or is skipped depending on the left:

```console runnable
$ cat > shortcircuit.ts <<'EOF'
function loud(): string {
  console.log("loud ran")
  return "value"
}
const ok = false
const r = ok && loud()
console.log(r)
const name = "" || "anonymous"
console.log(name)
EOF

$ node shortcircuit.ts
false
anonymous
```

Look at what is *not* there: `loud ran` never printed. In `ok && loud()`, `ok` is `false`, so `&&` settles on `false` immediately and never calls `loud()` — the side effect was skipped. `r` is that left operand, `false`. The `"" || "anonymous"` line is the default-value pattern: `""` is falsy, so `||` moves to `"anonymous"`. These are idioms you will read constantly: `user && user.save()` to act only when `user` exists, `input || "default"` to supply a fallback. Remember from the operators module that `||` falls back on *any* falsy value; when `0` or `""` should be kept, use `??` instead.

```quiz
id: cf-ts-expr
question: "Why can you write `const x = cond ? a : b` but not `const x = if (cond) a; else b;`?"
options:
  - text: "The ternary is an expression (it has a value); an `if` is a statement (it does not)"
    correct: true
  - "`if` is slower"
  - "`if` cannot be used inside a function"
  - "They are the same; both forms work"
explain: "A ternary evaluates to one of its two operands, so its result can be assigned. An `if` performs an action and produces no value, so there is nothing to assign."
```

```quiz
id: cf-ts-shortcircuit
question: "In `ok && loud()` where `ok` is `false`, is `loud()` called?"
options:
  - text: "No — `&&` short-circuits on the falsy left operand and never evaluates the right"
    correct: true
  - "Yes, both operands always evaluate"
  - "Only if `loud` returns a truthy value"
  - "It throws because `ok` is false"
explain: "`&&` stops at the first falsy operand and returns it without evaluating the right side. Since `ok` is false, `loud()` is never called — which is how `&&` doubles as a guard."
```

```mistakes
- **Deep-nesting ternaries.** Two or three levels is the limit of readability. Beyond that, an `if`/`else if` ladder or a `switch` is clearer.
- **Using a ternary for side effects.** `cond ? doA() : doB()` works but reads oddly; an `if` states intent better when you want an action, not a value.
- **Reaching for `||` when `0`/`""` is valid.** `||` falls back on every falsy value. Use `??` to default only on `null`/`undefined`.
- **Forgetting the parentheses when mixing operators.** A ternary inside a larger expression often needs `( )` to group as you intend; when unsure, add them.
```

## Practice

```task
id: cf-ts-sign
title: Classify a number with a chained ternary
goal: |
  Work in `~/lab/control-flow/choose`. Write `sign.ts` with a function `sign(n: number)` that returns `"zero"` when `n` is `0`, `"positive"` when it is greater than `0`, and `"negative"` otherwise — using a single chained ternary, no `if`. Print `sign(-3)`, `sign(0)` and `sign(5)`:

  ```
  negative
  zero
  positive
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/choose
hints:
  - 'Test zero first: `n === 0 ? "zero" : ...`.'
  - 'The else branch is itself a ternary: `n > 0 ? "positive" : "negative"`.'
  - 'Return the whole expression.'
checks:
  - name: The three inputs classify correctly
    run: cd /home/learner/lab/control-flow/choose && node sign.ts
    expect: |
      negative
      zero
      positive
  - name: It uses a ternary, not if
    run: cd /home/learner/lab/control-flow/choose && grep -q '?' sign.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/choose
  cat > sign.ts <<'EOF'
  function sign(n: number): string {
    return n === 0 ? "zero" : n > 0 ? "positive" : "negative"
  }
  console.log(sign(-3))
  console.log(sign(0))
  console.log(sign(5))
  EOF
  node sign.ts
```
