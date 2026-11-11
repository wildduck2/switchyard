---
id: array-methods
title: Array methods
summary: "The four array methods you reach for daily — `map`, `filter`, `reduce` and `find` — each build a result without mutating the original, and each carries a precise type the compiler works out from your callback. This lesson runs all four, reads the type each returns (including why `find` gives `T | undefined`), and shows how `map` can change the element type while `filter` keeps it."
minutes: 25
objectives:
  - "Transform every element with `map`, and see the element type change"
  - "Keep some elements with `filter`, preserving the element type"
  - "Fold an array to one value with `reduce`"
  - "Search with `find`, and handle the `T | undefined` it returns"
  - "Prefer these non-mutating methods over hand-written loops"
sources:
  - title: "MDN: Array.prototype.map"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/map
  - title: "MDN: Array.prototype.filter"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/filter
  - title: "MDN: Array.prototype.reduce"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/reduce
resources:
  - title: "MDN: Array.prototype.find"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/find
    kind: reference
    note: "The method that returns the first match or `undefined`. Read it for the exact return contract, which is why TypeScript types the result `T | undefined`."
  - title: "MDN: Array instance methods"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array#instance_methods
    kind: docs
    note: "The full catalogue — `some`, `every`, `flatMap`, `slice` and the rest. Keep it open; most array work is one of these methods away."
---

## Four methods, one array, no mutation

Instead of writing loops, you transform arrays with methods that each take a callback and return a new result, leaving the original untouched. The four you will use most:

- `map` — run every element through a function, collecting the results.
- `filter` — keep the elements for which a test is true.
- `reduce` — fold the whole array down to a single value.
- `find` — return the first element that matches, or `undefined`.

Run all four on one array:

```console runnable
$ mkdir -p ~/lab/arrays-and-tuples/methods

$ cd ~/lab/arrays-and-tuples/methods

$ cat > four.ts <<'EOF'
const nums = [1, 2, 3, 4]
console.log(nums.map(n => n * 2))
console.log(nums.filter(n => n % 2 === 0))
console.log(nums.reduce((acc, n) => acc + n, 0))
console.log(nums.find(n => n > 2))
console.log(nums.find(n => n > 99))
EOF

$ node four.ts
[ 2, 4, 6, 8 ]
[ 2, 4 ]
10
3
undefined
```

`map` doubled every element. `filter` kept the even ones. `reduce` added them up, starting from `0` (the second argument is the initial accumulator). `find` returned `3`, the first element over `2` — and on the last line, with nothing over `99`, it returned `undefined`. None of these changed `nums`; each returned something new.

## map can change the type; filter cannot

The type a method returns is not guessed — the compiler computes it from your callback. `filter` always returns the same element type, because it only ever removes elements. `map` returns whatever your callback returns, which is often a *different* type:

```console runnable
$ cat > maptype.ts <<'EOF'
const nums = [1, 2, 3]
const labels = nums.map(n => `#${n}`)
EOF

$ tsc --declaration --emitDeclarationOnly maptype.ts

$ cat maptype.d.ts
declare const nums: number[];
declare const labels: string[];
```

The callback `n => \`#${n}\`` returns a string, so `nums.map(...)` is typed `string[]` — a `number[]` went in, a `string[]` came out, and the compiler tracked the change with no annotation from you. This is the heart of why typed array methods are pleasant: the result type follows the data.

```quiz
id: am-map-type
question: "`const out = [1, 2, 3].map(n => n > 1)`. What is the type of `out`?"
options:
  - text: "`boolean[]` — `map` returns an array of whatever the callback returns, and `n > 1` is a boolean"
    correct: true
  - "`number[]`, the type that went in"
  - "`boolean`, a single value"
  - "`(number | boolean)[]`"
explain: "`map` produces an array of the callback's return type. The callback returns a `boolean`, so the result is `boolean[]`. `map` can change the element type; `filter` cannot."
```

## find returns T or undefined

`find` is the one with a catch in its type. It returns a matching element — but if nothing matches, it returns `undefined`, so its type is `T | undefined`, and the compiler makes you deal with the missing case:

```console runnable
$ cat > findtype.ts <<'EOF'
const nums = [1, 2, 3]
const found = nums.find(n => n > 1)
EOF

$ tsc --declaration --emitDeclarationOnly findtype.ts

$ cat findtype.d.ts
declare const nums: number[];
declare const found: number | undefined;
```

`found` is `number | undefined`, not `number`. Before you can treat it as a number — call a method on it, do arithmetic — you have to rule out the `undefined`, with an `if`, a `??` default, or the narrowing you will meet in a later module. That is the type system doing its job: `find` genuinely might not find anything, and the type says so.

```quiz
id: am-find-undefined
question: "Why is the result of `arr.find(...)` typed `T | undefined`?"
options:
  - text: "Because `find` returns `undefined` when no element matches, so the type must allow that case"
    correct: true
  - "Because `find` is slow"
  - "Because `find` mutates the array"
  - "Because `find` always returns `undefined`"
explain: "`find` returns the first matching element, or `undefined` if there is none. The type `T | undefined` forces you to handle the not-found case before using the value as a `T`."
```

## Chaining, and why these beat a loop

Because each method returns a new array, you can chain them — filter, then map, then reduce — reading the pipeline top to bottom. The methods say *what* you want (keep the evens, double them, sum them) rather than *how* to loop, and the types flow through each step. A hand-written `for` loop can do the same work, but it mutates an accumulator, is easy to get wrong at the boundaries, and tells the compiler less. Reach for `map`, `filter` and `reduce` first; drop to a loop only when you need to stop early or the logic does not fit.

```mistakes
- **Expecting `map`/`filter` to change the original.** They return a new array; the original is untouched. Assign the result, or it is lost.
- **Forgetting `reduce`'s initial value.** `reduce((a, b) => a + b, 0)` — the `0` seeds the accumulator and sets its type. Omitting it changes the behaviour and the type.
- **Using the result of `find` without checking.** It is `T | undefined`. Narrow it first, or the compiler stops you (and a runtime crash waits if you force it).
- **Reaching for a `for` loop by habit.** For transform-and-collect work, the array methods are clearer and better typed. Save loops for early exit or genuinely imperative steps.
```

## Practice

```task
id: am-pipeline
title: Filter, map and sum
goal: |
  Work in `~/lab/arrays-and-tuples/methods`. Write `prices.ts` with a `const prices = [5, 12, 3, 20, 8]`. Print, one per line:

  - the prices above `10`, as an array (use `filter`);
  - every price with tax added — each multiplied by `2` — as an array (use `map`);
  - the total of all prices (use `reduce` with an initial `0`).

  The output must be exactly:

  ```
  [ 12, 20 ]
  [ 10, 24, 6, 40, 16 ]
  48
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/methods
hints:
  - '`prices.filter(p => p > 10)` keeps the big ones.'
  - '`prices.map(p => p * 2)` returns a new array.'
  - '`prices.reduce((acc, p) => acc + p, 0)` folds to the total.'
checks:
  - name: The filter, map and reduce results print in order
    run: cd /home/learner/lab/arrays-and-tuples/methods && node prices.ts
    expect: |
      [ 12, 20 ]
      [ 10, 24, 6, 40, 16 ]
      48
solution: |
  cd ~/lab/arrays-and-tuples/methods
  cat > prices.ts <<'EOF'
  const prices = [5, 12, 3, 20, 8]
  console.log(prices.filter(p => p > 10))
  console.log(prices.map(p => p * 2))
  console.log(prices.reduce((acc, p) => acc + p, 0))
  EOF
  node prices.ts
```

```task
id: am-find-default
title: Handle a find that misses
goal: |
  Still in `~/lab/arrays-and-tuples/methods`, write `lookup.ts` with a `const names = ["ada", "bo", "cy"]`. Use `find` to get the first name longer than `2` characters, and the first name longer than `10` characters. Because `find` can return `undefined`, default each with `?? "none"` before printing.

  The output must be exactly:

  ```
  ada
  none
  ```
setup: |
  mkdir -p /home/learner/lab/arrays-and-tuples/methods
hints:
  - '`names.find(n => n.length > 2)` returns `string | undefined`.'
  - 'Default the miss with `?? "none"`.'
  - 'The second search finds nothing, so it prints `none`.'
checks:
  - name: The found name and the defaulted miss print in order
    run: cd /home/learner/lab/arrays-and-tuples/methods && node lookup.ts
    expect: |
      ada
      none
  - name: The miss is defaulted with the nullish operator
    run: cd /home/learner/lab/arrays-and-tuples/methods && grep -q '??' lookup.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/arrays-and-tuples/methods
  cat > lookup.ts <<'EOF'
  const names = ["ada", "bo", "cy"]
  console.log(names.find(n => n.length > 2) ?? "none")
  console.log(names.find(n => n.length > 10) ?? "none")
  EOF
  node lookup.ts
```
