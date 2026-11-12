---
id: iterating-arrays
title: Iterating arrays
summary: "There are several ways to walk an array, and they are not interchangeable: `for...of` gives you the values, `entries()` gives you index-and-value pairs, `forEach` runs a callback per element, and `for...in` — which you should not use on arrays — gives string keys. This lesson runs each, shows the typed value it hands you, and settles when to reach for which, including why `for...of` is the one you want by default."
minutes: 20
objectives:
  - "Walk an array's values with `for...of`"
  - "Get both index and value with `entries()`"
  - "Run a callback per element with `forEach`, and know its limits"
  - "Avoid `for...in` on arrays, and say why"
  - "Choose the right loop for the job"
sources:
  - title: "MDN: for...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...of
  - title: "MDN: Array.prototype.entries"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/entries
  - title: "MDN: Array.prototype.forEach"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/forEach
resources:
  - title: "MDN: for...in"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...in
    kind: reference
    note: "The loop to avoid on arrays — it walks enumerable keys as strings, not values. Read it to understand exactly why it is wrong for arrays and right for plain objects."
  - title: "MDN: Iteration protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols
    kind: docs
    note: "What makes an array iterable, and so what `for...of` consumes. The groundwork for the iterators module later in the course."
---

## for...of walks the values

`for...of` is the default way to loop an array. It hands you each **value** in turn, already typed as the element type — no index arithmetic, no off-by-one:

```console runnable
$ mkdir -p ~/lab/arrays-and-tuples/iterate

$ cd ~/lab/arrays-and-tuples/iterate

$ cat > forof.ts <<'EOF'
const names = ["ada", "bob", "cy"]
for (const name of names) {
  console.log(name)
}
EOF

$ node forof.ts
ada
bob
cy
```

`name` is each string in order. Because it is the value you almost always want, `for...of` is the loop to reach for first. It also supports `break` and `continue`, which the callback-based `forEach` does not — so when you might need to stop early, `for...of` is the one that can.

## entries() gives index and value

When you need the index too, call `entries()`, which yields a `[index, value]` tuple each step. Destructure it in the loop header:

```console runnable
$ cat > entries.ts <<'EOF'
const names = ["ada", "bob"]
for (const [i, name] of names.entries()) {
  console.log(`${i}: ${name}`)
}
EOF

$ node entries.ts
0: ada
1: bob
```

`i` is the `number` index, `name` the `string` value, each correctly typed from the tuple. This is the clean way to get both — far better than a C-style `for (let i = 0; ...)` with manual indexing, and it keeps the value typed.

```quiz
id: it-entries
question: "What does each step of `for (const [i, name] of names.entries())` give you?"
options:
  - text: "A `[number, string]` pair — the index and the value"
    correct: true
  - "Just the value"
  - "Just the index"
  - "The string keys of the array"
explain: "`entries()` yields an `[index, value]` tuple per element, which you destructure into the index (`number`) and the value (the element type). It is the idiomatic way to loop with both."
```

## forEach runs a callback

`forEach` calls a function once per element, passing the value and its index. It reads well for a simple side effect over every element:

```console runnable
$ cat > foreach.ts <<'EOF'
const names = ["ada", "bob"]
names.forEach((name, i) => {
  console.log(i, name)
})
EOF

$ node foreach.ts
0 ada
1 bob
```

The catch is that `forEach` runs a function, so you **cannot `break` or `continue`** out of it, and a `return` only exits the current callback, not the loop. `await` inside a `forEach` callback does not pause the loop either. When you need any of those, use `for...of`. `forEach` is fine for a straight-through side effect and nothing more.

```quiz
id: it-foreach-break
question: "Why can't you `break` out of a `forEach`?"
options:
  - text: "`forEach` calls a function per element; `break` only works inside a loop statement, not a function body"
    correct: true
  - "`forEach` is asynchronous"
  - "`break` is deprecated"
  - "You can — `break` exits a `forEach` normally"
explain: "`forEach` takes a callback and invokes it for each element. `break` and `continue` are loop-statement keywords and have no meaning inside the callback. Use `for...of` when you need to stop early."
```

## Do not use for...in on an array

`for...in` looks like it should loop an array, but it does something else: it walks the **enumerable keys**, and for an array those keys are the **indices as strings**:

```console runnable
$ cat > forin.ts <<'EOF'
const names = ["ada", "bob"]
for (const key in names) {
  console.log(key, typeof key)
}
EOF

$ node forin.ts
0 string
1 string
```

Each `key` is `"0"`, `"1"` — a **string**, not the value, and not a number. `for...in` also walks inherited enumerable properties, which can surprise you. It is built for plain objects' keys, not arrays. On an array, reach for `for...of` (values), `entries()` (index and value), or a method like `map`. Save `for...in` for iterating an object's own keys, and even there `Object.keys` is usually clearer.

```mistakes
- **Using `for...in` on an array.** It yields string keys (`\"0\"`, `\"1\"`) and inherited properties, not values. Use `for...of` for values.
- **Trying to `break` out of `forEach`.** You can't — it is a callback. Use `for...of` when early exit matters.
- **Awaiting inside `forEach`.** The callback is not awaited, so the loop does not pause. Use `for...of` with `await` for sequential async work.
- **Hand-indexing with a C-style `for` to get the index.** `for (const [i, v] of arr.entries())` gives you both, correctly typed, with no off-by-one risk.
```

## Practice

```task
id: it-for-of-sum
title: Sum with for...of
goal: |
  Work in `~/lab/arrays-and-tuples/iterate`. Write `sum.ts` with a `const nums = [5, 10, 15]`. Use a `for...of` loop to add them into a running `let total = 0`, then print the total.

  The output must be exactly:

  ```
  30
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/iterate
hints:
  - 'Start `let total = 0` before the loop.'
  - 'Loop `for (const n of nums) { total += n }`.'
  - 'Print `total` after the loop.'
checks:
  - name: The running total prints
    run: cd /home/learner/lab/arrays-and-tuples/iterate && node sum.ts
    expect: '30'
  - name: It uses a for...of loop
    run: cd /home/learner/lab/arrays-and-tuples/iterate && grep -q 'of nums' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/iterate
  cat > sum.ts <<'EOF'
  const nums = [5, 10, 15]
  let total = 0
  for (const n of nums) {
    total += n
  }
  console.log(total)
  EOF
  node sum.ts
```

```task
id: it-entries-label
title: Number a list with entries()
goal: |
  Still in `~/lab/arrays-and-tuples/iterate`, write `menu.ts` with a `const items = ["soup", "bread", "pie"]`. Using `entries()`, print each item prefixed by its one-based position and a dot — so index `0` prints as `1. soup`.

  The output must be exactly:

  ```
  1. soup
  2. bread
  3. pie
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/iterate
hints:
  - 'Loop `for (const [i, item] of items.entries())`.'
  - 'The position is `i + 1`.'
  - 'Build the line with a template literal: `` `${i + 1}. ${item}` ``.'
checks:
  - name: Each item prints with its one-based number
    run: cd /home/learner/lab/arrays-and-tuples/iterate && node menu.ts
    expect: |
      1. soup
      2. bread
      3. pie
  - name: It uses entries()
    run: cd /home/learner/lab/arrays-and-tuples/iterate && grep -q 'entries()' menu.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/iterate
  cat > menu.ts <<'EOF'
  const items = ["soup", "bread", "pie"]
  for (const [i, item] of items.entries()) {
    console.log(`${i + 1}. ${item}`)
  }
  EOF
  node menu.ts
```
