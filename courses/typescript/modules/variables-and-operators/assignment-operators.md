---
id: assignment-operators
title: Assignment operators
summary: "Beyond plain `=`, JavaScript has compound assignment operators (`+=`, `-=`, `*=` and the rest) that apply an operation and store the result back in the same variable. It also has three logical-assignment operators, `??=`, `||=` and `&&=`, that mirror the logical operators from two lessons ago. Each assigns the right-hand value only when a condition on the left holds. Otherwise it short-circuits, so the right side is never evaluated and nothing is assigned. This lesson covers both families and what that short-circuit means in practice."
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
    note: "The third logical-assignment operator, which assigns only when the target is already truthy. It is less common than the other two, and the reference spells out its short-circuit rule."
  - title: "TypeScript 4.0: Short-circuiting assignment operators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#short-circuiting-assignment-operators
    kind: docs
    note: "The release note that brought `??=`, `||=` and `&&=` to TypeScript. It explains that they short-circuit, so the right side is not evaluated unless the assignment happens."
---

## Compound assignment

A compound assignment operator applies an operation to a variable and stores the result back in it. `x += 5` is shorthand for `x = x + 5`, and every arithmetic operator has one (`-=`, `*=`, `/=`, `%=`, `**=`):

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

`n += 5` makes `n` `15`, and `n **= 2` squares it to `225`. The last pair shows the string overload of `+` again. Because `s` holds a string, `s += "cd"` concatenates, giving `"abcd"`. A compound operator behaves like its base operator, so `+=` joins strings too. The variable must be declared with `let`, because the operator reassigns it. A `const` would give the `TS2588` error from the first lesson.

## ??= assigns only when nullish

The logical-assignment operators combine the logical operators from the lesson on `&&`, `||` and `??` with assignment. The most useful is `??=`, which assigns the right-hand value only when the variable is currently `null` or `undefined`. It fills in a default, in place, when the value is missing:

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

The first `name ??= "guest"` fires because `name` is `undefined`, so `name` becomes `"guest"`. The second `name ??= "other"` does not fire. `name` already holds `"guest"`, which is neither null nor undefined, so it stays `"guest"`. `??=` fills in a value only when one is missing, and leaves an existing value untouched, zero and the empty string included.

```quiz
id: ao-nullish-assign
question: "After `let x = 0; x ??= 99;`, what is `x`?"
options:
  - text: "`0`: `??=` assigns only when the target is null or undefined"
    correct: true
  - "`99`: `0` is falsy, so `??=` replaces it"
  - "`99`: `??=` always assigns the right-hand value"
  - "A type error: `??=` needs a type that includes `null`"
explain: "`??=` mirrors `??`, so it triggers only on null or undefined. `0` is a real value, so no assignment happens and `x` stays `0`. `||=` would overwrite it to `99`."
```

## ||= and &&=

The other two mirror `||` and `&&`. `||=` assigns when the target is falsy, so unlike `??=` it overwrites `0`, `""` and `false`. `&&=` is the opposite. It assigns only when the target is already truthy:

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

`title ||= "untitled"` fires because `""` is falsy, so `title` becomes `"untitled"`. It would also overwrite an empty string you meant to keep, which is why `??=` is usually the safer default. `count &&= count + 1` fires because `5` is truthy, incrementing `count` to `6`. Had `count` been `0`, the `&&=` would have left it `0`. Use `&&=` to update a value only when it is already truthy, for example to transform a value that may be absent without creating one.

## They short-circuit

Logical assignment also short-circuits. The right-hand side is evaluated, and the assignment performed, only when the condition calls for it. `a ??= compute()` does not call `compute()` at all if `a` already has a value. This matters when the right side is expensive or has a side effect. `cache ??= loadFromDisk()` reads the disk on the first call and never again. The long form `a = a ?? compute()` also skips `compute()`, because `??` short-circuits too. The difference is the assignment. The long form always writes `a` back, even when nothing changed, while `a ??= compute()` assigns nothing when `a` is already set.

```mistakes
- **Using `||=` where `??=` is meant.** `||=` overwrites `0`, `\"\"` and `false`. If those are valid values, use `??=`, which only fills in null or undefined.
- **Assuming the right side always runs.** Logical assignment short-circuits, so `a ??= expensive()` skips `expensive()` when `a` is already set. Do not rely on a side effect in that right-hand side.
- **Using `+=` on a `const`.** Compound operators reassign, so the target must be `let`. A `const` gives `TS2588`.
- **Forgetting `+=` concatenates strings.** If the variable holds a string, `+=` joins rather than adds, the same overload plain `+` has.
```

## Practice

```task
id: ao-fill-defaults
title: Fill in defaults in place
goal: |
  Work in `~/lab/variables-and-operators/assignment`. Write `settings.ts` with a function `withDefaults(theme: string | undefined, retries: number | undefined)` that fills in missing values in place using `??=`, then prints them. Default `theme` to `"light"` and `retries` to `0`. A `retries` of `0` that is passed in is a real value, and `??=` keeps it.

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
