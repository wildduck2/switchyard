---
id: ternary-and-short-circuits
title: The ternary and short-circuits
summary: "Two tools pick a value or run code without a full `if`. The conditional operator `cond ? a : b`, also called the ternary, is an *expression*. It evaluates to one of two values, so you can assign its result, which you cannot do with an `if` statement. And because `&&` and `||` short-circuit, stopping as soon as the answer is settled, they also work as control flow. `cond && doThing()` runs the right side only when the left is truthy. This lesson uses both, and draws the line between an expression you can assign and a statement you cannot."
minutes: 15
objectives:
  - "Choose a value with the ternary `cond ? a : b` and assign the result"
  - "Chain ternaries for a few cases, and know when it hurts readability"
  - "Use `&&` and `||` short-circuiting to run code conditionally"
  - "Tell an expression, which has a value, from a statement, which does not"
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
    note: "The guide behind this lesson's main distinction: an expression produces a value, and a statement performs an action. That is why a ternary can be assigned and an `if` cannot."
  - title: "MDN: Short-circuit evaluation"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND#short-circuit_evaluation
    kind: reference
    note: "The rule that `&&` stops at the first falsy operand and `||` at the first truthy one, without evaluating the rest. Guard expressions depend on it."
---

## The ternary is an expression

An `if` is a *statement*. It performs an action but has no value, so you cannot assign it. The conditional operator `cond ? whenTrue : whenFalse` is an *expression*. It evaluates to one of its two sides, and you can assign that value, return it or pass it along:

```console runnable
$ mkdir -p ~/lab/control-flow/choose

$ cd ~/lab/control-flow/choose

$ cat > ternary.ts <<'EOF'
const age = 20
const ageGroup = age >= 18 ? "adult" : "minor"
console.log(ageGroup)
const n = 0
console.log(n === 0 ? "zero" : n > 0 ? "positive" : "negative")
EOF

$ node ternary.ts
adult
zero
```

`age >= 18 ? "adult" : "minor"` produces `"adult"` because the condition is true, and that value is assigned to `ageGroup` in one line. The second example chains two ternaries. The inner one is the false side of the outer one, as if written `n === 0 ? "zero" : (n > 0 ? "positive" : "negative")`, so it reads as "zero, else positive, else negative". For `n = 0` it stops at `"zero"`. A short chain like this is fine, but stack four or five and nobody can read it, so use an `if`/`else if` chain or a `switch` instead. A ternary is best when you need a value from a two- or three-way choice.

## && and || as control flow

Because `&&` and `||` *short-circuit*, they also give you a compact way to run code conditionally. `&&` evaluates its right side only if the left is truthy, and `||` evaluates its right side only if the left is falsy. So whether the right side runs, including any function call with a side effect, depends on the left:

```console runnable
$ cat > shortcircuit.ts <<'EOF'
function loud(): string {
  console.log("loud ran")
  return "value"
}
const ok = false
const r = ok && loud()
console.log(r)
const input = ""
const display = input || "anonymous"
console.log(display)
EOF

$ node shortcircuit.ts
false
anonymous
```

Notice what is missing: `loud ran` never printed. In `ok && loud()`, `ok` is `false`, so `&&` settles on `false` at once and never calls `loud()`, which skips the side effect. `r` is that left operand, `false`. The `input || "anonymous"` line is the default-value pattern. `input` holds `""`, which is falsy, so `||` moves on to `"anonymous"`. You will read these idioms often: `user && user.save()` acts only when `user` exists, and `input || "default"` supplies a fallback. As [[variables-and-operators]] showed, `||` falls back on any falsy value, so when `0` or `""` should be kept, use `??` instead.

```quiz
id: cf-ts-expr
question: "Why can you write `const x = cond ? a : b` but not `const x = if (cond) a; else b;`?"
options:
  - text: "The ternary is an expression, which has a value, and an `if` is a statement, which has none"
    correct: true
  - "Both forms work, because an `if` also evaluates to its branch's value"
  - "An `if` can be assigned only when both of its branches use braces"
  - "The ternary is faster, so it is the only form allowed in an initializer"
explain: "A ternary evaluates to one of its two operands, so its result can be assigned. An `if` performs an action and produces no value, so there is nothing to assign."
```

```quiz
id: cf-ts-shortcircuit
question: "In `ok && loud()` where `ok` is `false`, is `loud()` called?"
options:
  - text: "No, because `&&` stops at the falsy left operand and never evaluates the right"
    correct: true
  - "Yes, because both operands always evaluate"
  - "Yes, because `loud` must run before the result is known"
  - "It throws, because `ok` is false"
explain: "`&&` stops at the first falsy operand and returns it without evaluating the right side. Since `ok` is false, `loud()` is never called, which is what lets `&&` act as a guard."
```

```mistakes
- **Nesting ternaries deeply.** Two or three levels is as far as they stay readable. Beyond that, an `if`/`else if` chain or a `switch` is clearer.
- **Using a ternary for side effects.** `cond ? doA() : doB()` works but reads oddly. When you want an action instead of a value, an `if` states the intent better.
- **Using `||` when `0` or `""` is a valid value.** `||` falls back on every falsy value. Use `??` to fall back only on `null` or `undefined`.
- **Forgetting the parentheses when mixing operators.** A ternary inside a larger expression often needs `( )` to group the way you intend. When unsure, add them.
```

## Practice

```task
id: cf-ts-sign
title: Classify a number with a chained ternary
goal: |
  Work in `~/lab/control-flow/choose`. Write `sign.ts` with a function `sign(n: number)` that returns `"zero"` when `n` is `0`, `"positive"` when it is greater than `0`, and `"negative"` otherwise, using a single chained ternary, no `if`. Print `sign(-3)`, `sign(0)` and `sign(5)`:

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
