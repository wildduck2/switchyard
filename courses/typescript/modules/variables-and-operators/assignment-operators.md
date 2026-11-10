---
id: assignment-operators
title: Assignment operators
summary: "Beyond plain `=`, JavaScript has compound assignment operators — `+=`, `-=`, `*=` and the rest — that combine an operation with the assignment back into the same variable. It also has three logical-assignment operators, `??=`, `||=` and `&&=`, that mirror the logical operators from two lessons ago: each assigns the right-hand value only when a condition on the left holds, and short-circuits otherwise. This lesson covers both families, and the one subtlety that makes the logical ones more than shorthand: they only evaluate and assign the right side when they need to."
minutes: 20
objectives:
  - "Use compound assignment operators like `+=` and `**=`"
  - "Know that `+=` concatenates when the variable holds a string"
  - "Default a variable in place with `??=` only when it is null or undefined"
  - "Use `||=` and `&&=`, and say which values trigger each"
  - "Explain that logical assignment skips the right-hand side when it is not needed"
sources:
  - title: "MDN: Assignment operators"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators#assignment_operators
  - title: "MDN: Nullish coalescing assignment (??=)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing_assignment
  - title: "MDN: Logical OR assignment (||=)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_OR_assignment
resources:
  - title: "MDN: Logical AND assignment (&&=)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Logical_AND_assignment
    kind: reference
    note: "The third logical-assignment operator: assign only when the target is already truthy. Less common than the other two, but the reference spells out its short-circuit rule clearly."
  - title: "TypeScript 4.0: Short-circuiting assignment operators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#short-circuiting-assignment-operators
    kind: docs
    note: "Where `??=`, `||=` and `&&=` entered TypeScript, with the note that they short-circuit — the right side is not evaluated unless the assignment happens. The detail this lesson turns on."
---

## Compound assignment

A compound assignment operator applies an operation to a variable and stores the result back in it. `x += 5` is shorthand for `x = x + 5`, and every arithmetic operator has one — `-=`, `*=`, `/=`, `%=`, `**=`:

```console runnable
$ mkdir -p ~/lab/variables-and-operators/assignment

$ cd ~/lab/variables-and-operators/assignment

$ cat > compound.ts <<'EOF'
let n = 10
n += 5
console.log(n)
n **= 2
console.log(n)
let s = "ab"
s += "cd"
console.log(s)
EOF

$ node compound.ts
15
225
abcd
```

`n += 5` makes `n` `15`; `n **= 2` squares it to `225`. The last pair shows the same string overload `+` has: because `s` holds a string, `s += "cd"` concatenates, giving `"abcd"`. A compound operator inherits the behaviour of its base operator exactly — including `+=` joining strings. The variable must already be declared with `let`, since the operator reassigns it; a `const` would be the `TS2588` error from the first lesson.

## ??= assigns only when nullish

The logical-assignment operators pair the logical operators from the lesson on `&&`, `||` and `??` with assignment. The most useful is `??=`: it assigns the right-hand value only when the variable is currently `null` or `undefined`. It is the in-place version of "default this if it is missing":

```console runnable
$ cat > nullish.ts <<'EOF'
let name: string | undefined
name ??= "guest"
console.log(name)
name ??= "other"
console.log(name)
EOF

$ node nullish.ts
guest
guest
```

The first `name ??= "guest"` fires, because `name` is `undefined`, so `name` becomes `"guest"`. The second `name ??= "other"` does **not** fire — `name` already holds `"guest"`, which is neither null nor undefined — so it stays `"guest"`. That is the point: `??=` fills in a value only when one is missing, and leaves an existing value, zero and empty string included, untouched.

```quiz
id: ao-nullish-assign
question: "After `let x = 0; x ??= 99;`, what is `x`?"
options:
  - text: "`0` — `??=` assigns only when the target is null or undefined, and `0` is neither"
    correct: true
  - "`99`, because `0` is falsy"
  - "`0`, then `99` on the next read"
  - "A type error"
explain: "`??=` mirrors `??`: it triggers only on null or undefined. `0` is a real value, so no assignment happens and `x` stays `0`. `||=` would overwrite it to `99`."
```

## ||= and &&=

The other two mirror `||` and `&&`. `||=` assigns when the target is **falsy** (so it overwrites `0`, `""` and `false`, unlike `??=`). `&&=` is the opposite — it assigns only when the target is already **truthy**:

```console runnable
$ cat > others.ts <<'EOF'
let title = ""
title ||= "untitled"
console.log(title)
let count = 5
count &&= count + 1
console.log(count)
EOF

$ node others.ts
untitled
6
```

`title ||= "untitled"` fires because `""` is falsy, so `title` becomes `"untitled"` — note this would overwrite a legitimate empty string, which is why `??=` is usually the safer default. `count &&= count + 1` fires because `5` is truthy, incrementing `count` to `6`; had `count` been `0`, the `&&=` would have left it `0`. `&&=` is the "update it only if it is already set" operator — useful for transforming a value that may be absent without introducing one.

## They short-circuit

The subtlety that makes these more than shorthand: logical assignment **short-circuits**. The right-hand side is evaluated, and the assignment performed, only when the condition calls for it. `a ??= compute()` does not call `compute()` at all if `a` already has a value. This matters when the right side is expensive or has a side effect — `cache ??= loadFromDisk()` reads the disk only on the first call, then never again. It is not equal to `a = a ?? compute()`, which would always evaluate `compute()`; the assignment form skips it. Keep that in mind whenever the right side does real work.

```mistakes
- **Using `||=` where `??=` is meant.** `||=` overwrites `0`, `\"\"` and `false`. If those are valid values, use `??=`, which only fills in null or undefined.
- **Assuming the right side always runs.** Logical assignment short-circuits: `a ??= expensive()` skips `expensive()` when `a` is already set. Do not rely on a side effect in that right-hand side.
- **Reaching for `+=` on a `const`.** Compound operators reassign, so the target must be `let`. A `const` gives `TS2588`.
- **Forgetting `+=` concatenates strings.** If the variable holds a string, `+=` joins rather than adds, the same overload plain `+` has.
```

## Practice

```task
id: ao-fill-defaults
title: Fill in defaults in place
goal: |
  Work in `~/lab/variables-and-operators/assignment`. Write `settings.ts` with a function `withDefaults(theme: string | undefined, retries: number | undefined)` that fills in missing values in place using `??=`, then prints them. Default `theme` to `"light"` and `retries` to `0`. Crucially, a `retries` of `0` that is passed in must be kept — `??=` guarantees that.

  Call `withDefaults(undefined, undefined)` then `withDefaults("dark", 0)`, printing `theme` and `retries` on their own lines for each call:

  ```
  light
  0
  dark
  0
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/assignment
hints:
  - 'Copy each parameter into a `let`, then `t ??= "light"` and `r ??= 0`.'
  - '`??=` keeps a passed-in `0`, where `||=` would replace it.'
  - 'Print theme then retries for each call, in order.'
checks:
  - name: Defaults fill in but a real zero is kept
    run: cd /home/learner/lab/variables-and-operators/assignment && node settings.ts
    expect: |
      light
      0
      dark
      0
  - name: It uses nullish assignment
    run: cd /home/learner/lab/variables-and-operators/assignment && grep -q '??=' settings.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/assignment
  cat > settings.ts <<'EOF'
  function withDefaults(theme: string | undefined, retries: number | undefined) {
    let t = theme
    let r = retries
    t ??= "light"
    r ??= 0
    console.log(t)
    console.log(r)
  }
  withDefaults(undefined, undefined)
  withDefaults("dark", 0)
  EOF
  node settings.ts
```

```task
id: ao-accumulate
title: Build a total with compound assignment
goal: |
  Still in `~/lab/variables-and-operators/assignment`, write `basket.ts` that starts a `let total = 0`, then uses `+=` in a loop to add each price in `[4.5, 3, 2.5]`, and prints the total:

  ```
  10
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/assignment
hints:
  - 'Loop with `for (const price of [4.5, 3, 2.5])`.'
  - 'Add each with `total += price`.'
  - '4.5 + 3 + 2.5 is 10.'
checks:
  - name: The accumulated total is correct
    run: cd /home/learner/lab/variables-and-operators/assignment && node basket.ts
    expect: '10'
  - name: It accumulates with compound assignment
    run: cd /home/learner/lab/variables-and-operators/assignment && grep -q '+=' basket.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/assignment
  cat > basket.ts <<'EOF'
  let total = 0
  for (const price of [4.5, 3, 2.5]) {
    total += price
  }
  console.log(total)
  EOF
  node basket.ts
```
