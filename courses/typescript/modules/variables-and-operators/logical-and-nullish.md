---
id: logical-and-nullish
title: Logical and nullish operators
summary: "Three operators combine conditions: `&&`, `||` and `??`. You met the first two with truthiness, and they return one of their operands, chosen by whether it is truthy. The third, `??`, is the nullish coalescing operator. It falls back only on `null` and `undefined`, so use it when `0` and the empty string are real values you want to keep. This lesson sharpens the difference, shows how short-circuiting makes these operators a form of control flow, and explains why the compiler makes you add parentheses when you mix `??` with the others."
minutes: 20
objectives:
  - "Combine conditions with `&&`, `||` and `??`"
  - "Know that `&&` and `||` return an operand, chosen by truthiness"
  - "Default a value only on `null` or `undefined` with `??`, not on any falsy value"
  - "Rely on short-circuit evaluation to skip the right-hand side"
  - "Add parentheses when mixing `??` with `&&` or `||`, as the compiler requires"
sources:
  - title: "MDN: Nullish coalescing (??)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing
  - title: "MDN: Logical AND (&&)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND
  - title: "MDN: Logical OR (||)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_OR
resources:
  - title: "MDN: Short-circuit evaluation"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators#short-circuit_evaluation
    kind: docs
    note: "Why `&&` and `||` do not always evaluate their right-hand side. It is how guard expressions work, and why a side effect on the right may never run."
  - title: "TypeScript 3.7: Nullish coalescing"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#nullish-coalescing
    kind: reference
    note: "The release note that brought `??` to TypeScript, with the rule that it triggers only on `null` and `undefined`."
---

## && and || return an operand

`&&` and `||` do not return `true` or `false`. They return one of their operands, chosen by truthiness, as you saw in the boolean lesson of [[values-and-primitive-types]]. `||` returns the first truthy operand, and `&&` returns the first falsy one. Each returns the last operand if none qualifies:

```console runnable
$ mkdir -p ~/lab/variables-and-operators/logic

$ cd ~/lab/variables-and-operators/logic

$ cat > ops.ts <<'EOF'
const a = true
const b = false
console.log(a && b)
console.log(a || b)
EOF

$ node ops.ts
false
true
```

With plain booleans the result looks like ordinary logic. With other values it does more. `input || "anonymous"` returns `input` when it is a non-empty string and `"anonymous"` otherwise, because `||` returns the first truthy operand. `user && user.name` returns `user.name` only when `user` is truthy. These are the everyday default and guard patterns.

## ?? defaults only on null and undefined

The trouble with `||` as a default is that it fires on every falsy value, including `0`, `""` and `false`, which are often real values. The nullish coalescing operator `??` fixes that. It falls back only when the left side is `null` or `undefined`, and keeps every other value, zero and the empty string included:

```console runnable
$ cat > nullish.ts <<'EOF'
console.log(0 || 5)
console.log(0 ?? 5)
console.log("" || "fallback")
console.log("" ?? "fallback")
console.log(null ?? "default")
EOF

$ node nullish.ts
5
0
fallback

default
```

Line by line, `0 || 5` is `5`, because `0` is falsy and `||` moves on, which discards a real zero. `0 ?? 5` is `0`, because zero is neither null nor undefined, so `??` keeps it. `"" || "fallback"` is `"fallback"`, while `"" ?? "fallback"` is `""`, the blank line, so the empty string survives. Only `null ?? "default"` falls back, giving `"default"`. As in [[values-and-primitive-types]], these literals run under `node` but not under `tsc`, which reports `TS2869`, `TS2871` and `TS2873` for operands whose answer is fixed. In real code each left side is a variable.

Use `??` when `0`, `""` and `false` are values you want to keep, and `||` only when any falsy value should trigger the default. For a configuration value that may be `0`, `count ?? 10` is correct and `count || 10` is a bug.

```quiz
id: ln-nullish-zero
question: "What does `0 ?? 5` evaluate to, and why?"
options:
  - text: "`0`: `??` falls back only on `null` or `undefined`, and `0` is neither"
    correct: true
  - "`5`: `0` is falsy"
  - "`0`: `??` never falls back"
  - "A type error"
explain: "`??` keeps any value that is not null or undefined, so a real `0` is kept. `0 || 5` would be `5`, because `||` fires on every falsy value. That difference makes `??` the right default when zero is meaningful."
```

## Short-circuiting is control flow

These operators are *lazy*. They evaluate their right-hand side only when they have to. `&&` stops at the first falsy operand and `||` stops at the first truthy one, so if the left side already decides the answer, the right side never runs. A function call on the right can be skipped entirely:

```console runnable
$ cat > shortcircuit.ts <<'EOF'
function touch() {
  console.log("touched")
  return true
}
console.log(false && touch())
console.log(true || touch())
EOF

$ node shortcircuit.ts
false
true
```

`"touched"` is never printed. `false && touch()` sees a falsy left side, returns `false`, and never calls `touch()`. `true || touch()` sees a truthy left side, returns `true`, and skips the call. So `&&` and `||` are control flow. `user && save(user)` runs `save` only when `user` is set, and `cache || compute()` computes only on a cache miss. The same laziness lets `obj && obj.prop` guard a property access, though the next lesson's `?.` does that more cleanly.

## Mixing ?? with && or ||

The language does not let `??` mix with `&&` or `||` without parentheses, because the intent would be ambiguous. Both the compiler and the JavaScript parser require you to add them:

```console runnable
$ cat > mix.ts <<'EOF'
const port = null
const value = port ?? 80 || 99
console.log(value)
EOF

$ tsc --noEmit mix.ts
mix.ts(2,15): error TS5076: '??' and '||' operations cannot be mixed without parentheses.
```

With `TS5076`, the compiler refuses to guess whether you meant `(port ?? 80) || 99` or `port ?? (80 || 99)`. Add the parentheses you intend, `(port ?? 80)` here, and the ambiguity is gone. The rule is deliberate. The language would rather make you be explicit than pick an order you did not mean.

```quiz
id: ln-mix-parens
question: "Why does `a ?? b || c` fail to compile?"
options:
  - text: "`??` cannot be mixed with `||` without parentheses"
    correct: true
  - "`??` is not a valid operator in TypeScript"
  - "`a` must be a boolean before it can be compared"
  - "`||` was removed in TypeScript 7"
explain: "The language refuses to assume whether you meant `(a ?? b) || c` or `a ?? (b || c)`. Add the parentheses you intend. The compiler reports TS5076 until you do."
```

```mistakes
- **Using `||` for a default when `0` or `""` is valid.** `count || 10` turns a real `0` into `10`. Use `count ?? 10` so only missing values default.
- **Expecting `&&` or `||` to return a boolean.** They return an operand, so `0 || 42` is `42` and `"a" && "b"` is `"b"`. Defaults and guards depend on that.
- **Forgetting the right side can be skipped.** `cond && work()` does not call `work` when `cond` is falsy. If you relied on that side effect always running, it will not.
- **Mixing `??` with `&&` or `||` without parentheses.** It is a compile error (TS5076). Parenthesise the part you mean.
```

## Practice

```task
id: ln-config-default
title: Default a port that may be zero
goal: |
  Work in `~/lab/variables-and-operators/logic`. Write `config.ts` with a function `resolvePort(given: number | null)` that returns `given` when it is a number, including `0`, and `8080` only when `given` is `null`. Use `??`, not `||`, so a real `0` is kept.

  Call it with `0`, then `null`, then `3000`, and print each result:

  ```
  0
  8080
  3000
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/logic
hints:
  - 'The body is `return given ?? 8080`.'
  - '`||` would wrongly turn `0` into `8080`, but `??` keeps it.'
  - 'Print the `0` call first.'
checks:
  - name: Zero is kept and null defaults
    run: cd /home/learner/lab/variables-and-operators/logic && node config.ts
    expect: |
      0
      8080
      3000
  - name: It uses the nullish operator, not logical OR
    run: cd /home/learner/lab/variables-and-operators/logic && grep -q '??' config.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/logic
  cat > config.ts <<'EOF'
  function resolvePort(given: number | null): number {
    return given ?? 8080
  }
  console.log(resolvePort(0))
  console.log(resolvePort(null))
  console.log(resolvePort(3000))
  EOF
  node config.ts
```

```task
id: ln-short-circuit
title: Guard a call with &&
goal: |
  Still in `~/lab/variables-and-operators/logic`, write `guard.ts` with a function `announce(name: string | null)` that calls ``console.log(`Hello, ${name}`)`` only when `name` is truthy, using a single `&&` expression and no `if`. Call `announce(null)`, which must print nothing, then `announce("Ada")`.

  The only output must be:

  ```
  Hello, Ada
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/logic
hints:
  - 'Write ``name && console.log(`Hello, ${name}`)``. The call runs only when `name` is truthy.'
  - '`announce(null)` short-circuits and logs nothing.'
  - 'Use a template literal for the greeting.'
checks:
  - name: Only the truthy name is announced
    run: cd /home/learner/lab/variables-and-operators/logic && node guard.ts
    expect: 'Hello, Ada'
  - name: The guard uses &&, not an if statement
    run: cd /home/learner/lab/variables-and-operators/logic && grep -q '&&' guard.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/logic
  cat > guard.ts <<'EOF'
  function announce(name: string | null) {
    name && console.log(`Hello, ${name}`)
  }
  announce(null)
  announce("Ada")
  EOF
  node guard.ts
```
