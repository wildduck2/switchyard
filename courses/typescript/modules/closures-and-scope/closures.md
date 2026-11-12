---
id: closures
title: "Closures"
summary: "A closure is a function bundled together with the variables it captured from the scope where it was defined — and because those variables stay alive as long as the function does, a closure can carry private, persistent state. This lesson builds a counter factory whose count survives between calls, shows that each call to the factory captures a fresh independent variable, and uses a closure to hide state so the only way to touch it is through the functions you choose to return — the pattern that gave JavaScript private state long before the `#` fields of a class."
minutes: 26
objectives:
  - "Define a closure as a function plus its captured variables"
  - "Return a function from a factory and keep state between calls"
  - "Show that each factory call captures a fresh, independent variable"
  - "Use a closure to keep state private, reachable only through returned functions"
  - "Relate closure privacy to class `#private` fields"
sources:
  - title: "MDN: Closures"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Closures
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "MDN: Functions guide"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Functions
resources:
  - title: "MDN: IIFE"
    url: https://developer.mozilla.org/en-US/docs/Glossary/IIFE
    kind: reference
    note: "The immediately-invoked function expression, a closure used once to seal variables away. The IIFE lesson later in this module builds on the privacy idea introduced here."
  - title: "You Don't Know JS: Scope & Closures"
    url: https://github.com/getify/You-Dont-Know-JS/blob/2nd-ed/scope-closures/README.md
    kind: docs
    note: "A book-length treatment of exactly this chain — lexical scope, hoisting, and closures — if you want the deep version of what this module covers in six lessons."
---

## A function remembers where it was born

A **closure** is a function together with the variables it captured from the scope where it was defined. When a function is created inside another scope and then survives past that scope — by being returned, stored, or passed along — it keeps a live reference to the variables it used. They do not disappear when the outer function returns; the closure holds them open.

The clearest example is a factory that returns a function:

```console runnable
$ mkdir -p ~/lab/closures-and-scope/closures

$ cd ~/lab/closures-and-scope/closures

$ cat > counter.ts <<'EOF'
function makeCounter() {
  let count = 0
  return function () {
    count += 1
    return count
  }
}
const next = makeCounter()
console.log(next())
console.log(next())
console.log(next())
const other = makeCounter()
console.log(other())
EOF

$ node counter.ts
1
2
3
1
```

`makeCounter` declares `count` and returns an inner function that reads and writes it. By the time you call `next()`, `makeCounter` has already returned — yet `count` is still there, because the returned function closed over it. Each call bumps the same captured `count`: `1`, `2`, `3`. The variable outlived the function that declared it.

## Each call captures a fresh variable

Look at the last two lines. `other = makeCounter()` calls the factory again, and `other()` prints `1`, not `4`. Every call to `makeCounter` runs the body afresh, creating a **new** `count` and a **new** inner function closed over that new variable. `next` and `other` are two independent closures with two separate counts — they share nothing.

A closure can capture a parameter just as easily, which makes a factory for configured functions:

```console runnable
$ cat > adder.ts <<'EOF'
function adder(base: number) {
  return (n: number) => base + n
}
const add10 = adder(10)
const add100 = adder(100)
console.log(add10(5))
console.log(add100(5))
EOF

$ node adder.ts
15
105
```

`adder(10)` returns an arrow function that captured `base = 10`; `adder(100)` returns one that captured `base = 100`. The two closures remember different `base` values, so `add10(5)` is `15` and `add100(5)` is `105`. This is the everyday use of closures: build a small, specialized function by capturing configuration.

```quiz
id: cl-fresh-capture
question: "Calling `makeCounter()` twice gives `next` and `other`. After `next()` returns `3`, what does the first `other()` return?"
options:
  - text: "`1` — each `makeCounter()` call captures its own fresh `count`"
    correct: true
  - "`4` — both closures share one `count`"
  - "`0` — `other` has not been initialized"
  - "It throws, because `count` is out of scope"
explain: "Every call to the factory runs its body again, creating a new `count` and a new inner function closed over it. `next` and `other` are independent closures with separate state, so `other()` starts from its own `count` at `1`."
```

## Closures make state private

The captured variable is reachable *only* through the functions that closed over it. Nothing outside can name it. That makes a closure a way to hide state and expose just the operations you choose:

```console runnable
$ cat > account.ts <<'EOF'
function openAccount(initial: number) {
  let balance = initial
  return {
    deposit(n: number) {
      balance += n
    },
    balance() {
      return balance
    },
  }
}
const acct = openAccount(100)
acct.deposit(50)
console.log(acct.balance())
EOF

$ node account.ts
150
```

`balance` is a plain `let` inside `openAccount`. The returned object exposes a `deposit` method and a `balance` reader, both closed over it, but there is no property that *is* `balance` — the variable is sealed inside the closure. Outside code can deposit and read, and nothing else. Start at `100`, deposit `50`, read `150`.

This is genuine privacy, and before classes had real `#private` fields (covered in [[classes]]), closures were *the* way to get it in JavaScript. The two approaches solve the same problem: `#balance` on a class and a captured `let balance` in a closure both make state that outside code cannot reach except through methods you provide.

```quiz
id: cl-privacy
question: "In `openAccount`, why can outside code not read `balance` directly?"
options:
  - text: "`balance` is a variable captured inside the closure; only the returned functions can reach it, and none exposes it as a property"
    correct: true
  - "`balance` is marked `private` with a keyword"
  - "`balance` is deleted after the function returns"
  - "`balance` is a global that outside code simply chooses not to touch"
explain: "The closure seals `balance` inside `openAccount`'s scope. The returned `deposit` and `balance` functions closed over it, but there is no handle to the variable itself from outside — closure-based privacy, the pre-`#` way to hide state."
```

```mistakes
- **Thinking a captured variable is a snapshot.** A closure holds a live reference, not a copy. If the variable changes, the closure sees the new value — that is how the counter accumulates.
- **Expecting two factory calls to share state.** Each call captures a fresh variable. `makeCounter()` twice gives two independent counts.
- **Assuming the captured variable dies when the outer function returns.** It stays alive as long as a closure references it — that is the whole point, and also why a forgotten closure can keep large objects in memory.
- **Reaching for a closure's captured variable from outside.** There is no name for it out there; the returned functions are the only door in.
```

## Practice

```task
id: cl-make-counter
title: A counter that starts where you say
goal: |
  Work in `~/lab/closures-and-scope/closures`. Write `start.ts` with a factory `counterFrom(start: number)` that returns a function; each call to that function returns the next integer, beginning at `start`. Make a counter from `10`, and print its first three results.

  The output must be exactly:

  ```
  10
  11
  12
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/closures
hints:
  - 'Capture a `let current = start` inside `counterFrom`.'
  - 'The returned function returns `current`, then increments it — or increments after returning.'
  - 'Call the returned function three times, each inside a `console.log`.'
checks:
  - name: The counter runs from its starting value
    run: cd /home/learner/lab/closures-and-scope/closures && node start.ts
    expect: |
      10
      11
      12
solution: |
  cd ~/lab/closures-and-scope/closures
  cat > start.ts <<'EOF'
  function counterFrom(start: number) {
    let current = start
    return function () {
      const value = current
      current += 1
      return value
    }
  }
  const count = counterFrom(10)
  console.log(count())
  console.log(count())
  console.log(count())
  EOF
  node start.ts
```

```task
id: cl-private-total
title: A running total with private state
goal: |
  Still in `~/lab/closures-and-scope/closures`, write `total.ts` with a factory `makeTotal()` that keeps a private running sum. It returns an object with `add(n: number)` to add to the sum and `value()` to read it. The sum variable must be captured inside the closure, not a property on the object.

  Add `3`, then `4`, then print the total:

  ```
  7
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/closures
hints:
  - 'Declare `let sum = 0` inside `makeTotal`.'
  - 'Return `{ add(n) { sum += n }, value() { return sum } }`.'
  - '`sum` stays private because only `add` and `value` closed over it.'
checks:
  - name: The private total accumulates
    run: cd /home/learner/lab/closures-and-scope/closures && node total.ts
    expect: "7"
solution: |
  cd ~/lab/closures-and-scope/closures
  cat > total.ts <<'EOF'
  function makeTotal() {
    let sum = 0
    return {
      add(n: number) {
        sum += n
      },
      value() {
        return sum
      },
    }
  }
  const t = makeTotal()
  t.add(3)
  t.add(4)
  console.log(t.value())
  EOF
  node total.ts
```
