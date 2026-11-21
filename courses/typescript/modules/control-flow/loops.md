---
id: loops
title: Loops
summary: "JavaScript has several loops, and choosing between them is a choice about what you are iterating. The C-style `for` counts with an index, and `while` repeats until a condition goes false. `for...of` walks the values of anything iterable, such as an array, a string or a Map. `for...in` walks the keys, which on an array means the string indices, a common trap. This lesson runs each one and sets out the one rule worth memorizing: `for...of` gives you values, and `for...in` gives you keys."
minutes: 20
objectives:
  - "Count with a C-style `for` and repeat with `while`"
  - "Walk the values of an iterable with `for...of`"
  - "Walk the keys of an object with `for...in`"
  - "Explain why `for...in` over an array yields string indices, and prefer `for...of` there"
sources:
  - title: "MDN: for"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for
  - title: "MDN: for...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...of
  - title: "MDN: for...in"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...in
resources:
  - title: "MDN: while"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/while
    kind: docs
    note: "The condition-first loop, and its `do...while` form that runs the body once before testing. Use it when you do not know the number of passes in advance."
  - title: "MDN: Iteration protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols
    kind: reference
    note: "What makes a value iterable, which is the protocol `for...of` uses. A later module covers it in full. This page explains why arrays, strings and Maps all work with it."
---

## Counting with for and while

The C-style `for` has three parts in its header: an initializer, a condition tested before each pass, and an update run after each pass. A `while` is simpler. It has only the condition, and repeats its body as long as that stays truthy:

```console runnable
$ mkdir -p ~/lab/control-flow/loops

$ cd ~/lab/control-flow/loops

$ cat > counting.ts <<'EOF'
for (let i = 1; i <= 3; i++) {
  console.log("for " + i)
}
let n = 3
while (n > 0) {
  console.log("while " + n)
  n--
}
EOF

$ node counting.ts
for 1
for 2
for 3
while 3
while 2
while 1
```

The `for` loop declares `i` as `1`, runs while `i <= 3`, and does `i++` after each pass, so it prints `1`, `2`, `3`. Declare the counter with `let`, not `const`, because it is reassigned every pass. The `while` loop keeps going until `n` reaches `0`. Forget the `n--` and it runs forever. A `while` has no place in its header for the update, so that mistake is easier to make than in a counting `for`.

## for...of walks values

To visit each value of an array, a string, a `Map`, a `Set` or anything else iterable, use `for...of`. It gives you the values directly, with no index to manage:

```console runnable
$ cat > forof.ts <<'EOF'
const colors = ["red", "green", "blue"]
for (const c of colors) {
  console.log(c)
}
for (const ch of "hi") {
  console.log(ch)
}
EOF

$ node forof.ts
red
green
blue
h
i
```

`c` is each element of `colors` in turn, and `ch` is each character of `"hi"`. Because you never touch an index, `for...of` is the clean default for doing something with every value. You can declare the loop variable `const`, since it is a fresh binding each pass rather than something you reassign. TypeScript types `c` as `string` here, inferred from the array's element type.

## for...in walks keys

`for...in` looks similar but does something different. It iterates the *keys* of an object, which are its property names. For a plain object, that is what you want:

```console runnable
$ cat > forin.ts <<'EOF'
const user = { name: "Ada", age: 36 }
for (const key in user) {
  console.log(key)
}
const arr = ["a", "b"]
for (const i in arr) {
  console.log(typeof i, i)
}
EOF

$ node forin.ts
name
age
string 0
string 1
```

The first loop prints the object's keys, `name` and `age`, which is useful. The second shows the trap. An array's keys are its indices, and `for...in` yields them as strings, not numbers. `typeof i` is `"string"`, and the values are `"0"` and `"1"`. So `for...in` over an array gives you `"0"`, `"1"` and so on as text, never the elements `"a"`, `"b"`. Use `for...of` to get an array's values, and keep `for...in` for the keys of plain objects. The rule in one line: `for...of` is values, `for...in` is keys.

```quiz
id: cf-lp-ofin
question: "You want each element of an array `items`. Which loop gives you the values directly?"
options:
  - text: "`for (const x of items)`"
    correct: true
  - "`for (const x in items)`"
  - "Both give the same thing"
  - "Neither, because you need `items.keys()`"
explain: "`for...of` iterates values. `for...in` iterates keys, and for an array those are the string indices `\"0\"`, `\"1\"` and so on, not the elements. Use `for...of` to visit values."
```

```quiz
id: cf-lp-forin-type
question: "In `for (const i in someArray)`, what is the type and value of `i` on the first pass of a non-empty array?"
options:
  - text: "The string `\"0\"`, because `for...in` keys are always strings"
    correct: true
  - "The number `0`, because array indices are numbers"
  - "The first element, because the loop visits the array's values"
  - "`undefined`, because the loop has not assigned it yet"
explain: "`for...in` yields property names, which are strings. An array's keys are its indices as strings, so `i` is `\"0\"`, `\"1\"` and so on. That causes bugs when code expects numbers or elements."
```

```mistakes
- **Using `for...in` on an array.** It gives string indices, not values, and can pick up extra enumerable properties. Use `for...of` for values.
- **Declaring a `for...of` or `for...in` variable with `let` out of habit.** It is a fresh binding each pass, so `const` works and shows the variable is not reassigned.
- **Forgetting the update in a `while`.** Without something that moves the condition toward false, a `while` loops forever.
- **Using a C-style `for` to visit values.** `for (let i = 0; i < a.length; i++)` works but is noisier than `for (const x of a)` when you do not need the index.
```

## Practice

```task
id: cf-lp-sum
title: Sum with for...of
goal: |
  Work in `~/lab/control-flow/loops`. Write `sum.ts` that declares `const prices = [10, 20, 30]`, adds them up with a `for...of` loop into a `let total`, and prints the total:

  ```
  60
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/loops
hints:
  - 'Start `let total = 0` before the loop.'
  - 'Loop with `for (const p of prices)` and do `total += p`.'
  - 'Print `total` after the loop.'
checks:
  - name: The values sum to 60
    run: cd /home/learner/lab/control-flow/loops && node sum.ts
    expect: '60'
  - name: It iterates values with for...of
    run: cd /home/learner/lab/control-flow/loops && grep -q 'of prices' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/loops
  cat > sum.ts <<'EOF'
  const prices = [10, 20, 30]
  let total = 0
  for (const p of prices) {
    total += p
  }
  console.log(total)
  EOF
  node sum.ts
```

```task
id: cf-lp-keys
title: List an object's keys
goal: |
  Still in `~/lab/control-flow/loops`, write `keys.ts` that declares `const user = { id: 1, name: "Ada", active: true }` and prints each key on its own line with a `for...in` loop, in declaration order:

  ```
  id
  name
  active
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/loops
hints:
  - 'Use `for (const key in user)`.'
  - 'Print `key`, not `user[key]`: you want the names.'
  - 'Object keys iterate in insertion order for string keys.'
checks:
  - name: The three keys print in order
    run: cd /home/learner/lab/control-flow/loops && node keys.ts
    expect: |
      id
      name
      active
  - name: It iterates keys with for...in
    run: cd /home/learner/lab/control-flow/loops && grep -q 'in user' keys.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/loops
  cat > keys.ts <<'EOF'
  const user = { id: 1, name: "Ada", active: true }
  for (const key in user) {
    console.log(key)
  }
  EOF
  node keys.ts
```
