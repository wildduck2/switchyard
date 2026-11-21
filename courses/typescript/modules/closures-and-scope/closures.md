---
id: closures
title: "Closures"
summary: "A closure is a function together with the variables that it captured from the scope where it was defined. Those variables stay alive as long as the function does, so a closure can carry private state that lasts between calls. This lesson builds a counter factory whose count survives between calls, and shows that each call to the factory captures a new, independent variable. Then it uses a closure to hide state, so that the only way to reach it is through the functions you return. That pattern gave JavaScript private state long before classes had `#` fields."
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
    note: "The glossary entry for an immediately invoked function expression, a function that runs as soon as it is defined. The iife-and-module-scope lesson later in this module uses one to keep variables private, building on the idea from this lesson."
  - title: "You Don't Know JS Yet: Scope & Closures"
    url: https://github.com/getify/You-Dont-Know-JS/blob/2nd-ed/scope-closures/README.md
    kind: docs
    note: "A free book on lexical scope, the scope chain, hoisting and closures, for the deeper version of what this module covers in six lessons."
---

## A function remembers where it was born

A *closure* is a function together with the variables that it captured from the scope where it was defined. When a function is created inside another scope and outlives that scope, because it is returned, stored or passed along, it keeps a live reference to the variables that it uses. They do not disappear when the outer function returns, because the closure keeps them alive.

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

`makeCounter` declares `count` and returns an inner function that reads and writes it. By the time you call `next()`, `makeCounter` has already returned, yet `count` is still there, because the returned function closed over it. Each call increments the same captured `count`, so the first three lines are `1`, `2` and `3`. The variable outlived the function that declared it.

## Each call captures a fresh variable

Look at the last two lines of the file. `other = makeCounter()` calls the factory again, and `other()` prints `1`, not `4`. Every call to `makeCounter` runs the body again and creates a new `count` and a new inner function closed over that new variable. `next` and `other` are two independent closures with two separate counts, and they share nothing.

A closure can capture a parameter too, which gives a factory for configured functions:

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

`adder(10)` returns an arrow function that captured `base = 10`, and `adder(100)` returns one that captured `base = 100`. The two closures remember different `base` values, so `add10(5)` is `15` and `add100(5)` is `105`. This is the everyday use of closures, building a small, specialized function by capturing its configuration.

```quiz
id: cl-fresh-capture
question: "Calling `makeCounter()` twice gives `next` and `other`. After `next()` returns `3`, what does the first `other()` return?"
options:
  - text: "`1`, because each `makeCounter()` call captures its own new `count`"
    correct: true
  - "`4`, because both closures share one `count`"
  - "`0`, because `other` has not been called before"
  - "Nothing, because it throws when `count` is out of scope"
explain: "Every call to the factory runs its body again and creates a new `count` and a new inner function closed over it. `next` and `other` are independent closures with separate state, so the first `other()` call returns `1` from its own `count`."
```

## Closures make state private

The captured variable can be reached only through the functions that closed over it, and nothing outside can name it. That makes a closure a way to hide state and expose only the operations that you choose:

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

`balance` is a plain `let` inside `openAccount`. The returned object has a `deposit` method and a `balance` method that reads the value, and both closed over the variable. No property of the object holds the variable, so it stays sealed inside the closure. Outside code can deposit and read, and nothing else. The account starts at `100`, the deposit adds `50`, and the read gives `150`.

This is real privacy. Before classes had `#private` fields, which [[classes]] covers, closures were the main way to get it in JavaScript. The two approaches solve the same problem. `#balance` on a class and a captured `let balance` in a closure both hold state that outside code can reach only through the methods you provide.

```quiz
id: cl-privacy
question: "In `openAccount`, why can outside code not read `balance` directly?"
options:
  - text: "Only the returned functions can reach it, because `balance` is a variable captured inside the closure and no property exposes it"
    correct: true
  - "The compiler forbids it, because `balance` is marked with the `private` keyword"
  - "It no longer exists, because `balance` is deleted when the function returns"
  - "Nothing stops it, because `balance` is a global that outside code chooses not to touch"
explain: "The closure seals `balance` inside the scope of `openAccount`. The returned `deposit` and `balance` functions closed over it, but outside code has no way to name the variable itself. That is privacy through a closure, the way to hide state before `#` fields existed."
```

```mistakes
- **Thinking a captured variable is a snapshot.** A closure holds a live reference, not a copy. If the variable changes, the closure sees the new value, which is how the counter accumulates.
- **Expecting two factory calls to share state.** Each call captures a new variable, so calling `makeCounter()` twice gives two independent counts.
- **Assuming the captured variable dies when the outer function returns.** It stays alive as long as a closure references it. That is what makes closures useful, and it is also why a forgotten closure can keep large objects in memory.
- **Trying to read a captured variable from outside.** Outside code has no name for it, and the returned functions are the only way in.
```

## Practice

```task
id: cl-make-counter
title: A counter that starts where you say
goal: |
  Work in `~/lab/closures-and-scope/closures`. Write `start.ts` with two parts:

  - A factory `counterFrom(start: number)` that returns a function. Each call to that function returns the next integer, beginning at `start`.
  - A counter made with `counterFrom(10)`, and three `console.log` calls that print its first three results.

  The output of `node start.ts` must be exactly:

  ```
  10
  11
  12
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/closures
hints:
  - 'Capture a `let current = start` inside `counterFrom`.'
  - 'The returned function saves `current`, increments it and returns the saved value.'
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
  Work in `~/lab/closures-and-scope/closures`. Write `total.ts` with a factory `makeTotal()` that keeps a private running sum. It returns an object with two methods, `add(n: number)` to add to the sum and `value()` to read it. The sum must be a variable captured inside the closure, not a property of the object. Add `3`, then `4`, and print the total.

  The output of `node total.ts` must be exactly:

  ```
  7
  ```
setup: |
  mkdir -p /home/learner/lab/closures-and-scope/closures
hints:
  - 'Declare `let sum = 0` inside `makeTotal`.'
  - 'Return `{ add(n: number) { sum += n }, value() { return sum } }`.'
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
