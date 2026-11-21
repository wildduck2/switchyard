---
id: array-methods
title: Array methods
summary: "`map`, `filter`, `reduce` and `find` are the four array methods you will use most. Each builds a result without changing the original, and the compiler works out the result's type from your callback. This lesson runs all four, reads the type each returns, including why `find` gives `T | undefined`, and shows how `map` can change the element type while `filter` can only keep it or narrow it."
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
    note: "The method that returns the first match or `undefined`. Its return contract is why TypeScript types the result `T | undefined`."
  - title: "MDN: Array instance methods"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array#instance_methods
    kind: docs
    note: "The full catalogue, including `some`, `every`, `flatMap` and `slice`. Most array jobs already have a method on this page."
---

## Four methods, one array, no mutation

Instead of writing loops, you transform arrays with methods that each take a callback and return a new result, leaving the original untouched. The four you will use most:

- `map`: run every element through a function, collecting the results.
- `filter`: keep the elements for which a test is true.
- `reduce`: fold the whole array down to a single value.
- `find`: return the first element that matches, or `undefined`.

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

`map` doubled every element. `filter` kept the even ones. `reduce` added them up. Its second argument, `0`, is the accumulator's starting value. `find` returned `3`, the first element over `2`, and on the last line, with nothing over `99`, it returned `undefined`. None of these changed `nums`. Each returned something new.

## map can change the type, filter can only narrow it

The compiler does not guess the type a method returns. It computes it from your callback. `map` returns an array of whatever the callback returns, which is often a different type. `filter` only removes elements, so its result keeps the element type, or a narrower one when the callback checks the type:

```console runnable
$ cat > maptype.ts <<'EOF'
const nums = [1, 2, 3]
const labels = nums.map(n => `#${n}`)
const evens = nums.filter(n => n % 2 === 0)
const maybe = [1, undefined, 3]
const present = maybe.filter(n => n !== undefined)
EOF

$ tsc --declaration --emitDeclarationOnly maptype.ts

$ cat maptype.d.ts
declare const nums: number[];
declare const labels: string[];
declare const evens: number[];
declare const maybe: (number | undefined)[];
declare const present: number[];
```

The callback `` n => `#${n}` `` returns a string, so `nums.map(...)` is typed `string[]`. A `number[]` went in, a `string[]` came out, and the compiler tracked the change with no annotation from you. That is why typed array methods are pleasant to use: the result type follows the data.

`evens` is still `number[]`, because removing elements cannot change what the rest are. `maybe` mixes numbers with `undefined`, so its type is `(number | undefined)[]`. The callback `n => n !== undefined` checks the type of each element, and since TypeScript 5.5 the compiler reads that check and types `present` as `number[]`. A callback that tests something else, like `n % 2 === 0`, says nothing about types, so the element type stays as it was.

```quiz
id: am-map-type
question: "`const out = [1, 2, 3].map(n => n > 1)`. What is the type of `out`?"
options:
  - text: "`boolean[]`, because `map` collects whatever the callback returns, and `n > 1` is a boolean"
    correct: true
  - "`number[]`, because the method keeps the element type of the array it was called on"
  - "`boolean`, because the comparison folds the array into one value"
  - "`(number | boolean)[]`, because the result mixes the old and new element types"
explain: "`map` produces an array of the callback's return type. The callback returns a `boolean`, so the result is `boolean[]`. `map` can change the element type, while `filter` can only keep it or narrow it."
```

## find returns T or undefined

`find` has a catch in its type. It returns a matching element, but when nothing matches it returns `undefined`. So its type is `T | undefined`, and the compiler makes you handle the missing case:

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

`found` is `number | undefined`, not `number`. Before you can treat it as a number, to call a method on it or do arithmetic, you have to rule out the `undefined` with an `if`, a `??` default or one of the other checks [[narrowing]] covers. The type is right to warn you, because `find` might come back empty.

```quiz
id: am-find-undefined
question: "Why is the result of `arr.find(...)` typed `T | undefined`?"
options:
  - text: "Because `find` returns `undefined` when no element matches, so the type must allow that case"
    correct: true
  - "Because `find` is slow, so its result may not be ready when you read it"
  - "Because `find` mutates the array, so the matched element may be gone when you read it"
  - "Because `find` always returns `undefined` and reports the match through its callback"
explain: "`find` returns the first matching element, or `undefined` if there is none. The type `T | undefined` forces you to handle the not-found case before using the value as a `T`."
```

## Chaining, and why these beat a loop

Because each method returns a new array, you can chain them and read the pipeline top to bottom. This one keeps the even numbers, doubles them and adds them up:

```console runnable
$ cat > chain.ts <<'EOF'
const nums = [1, 2, 3, 4]
const total = nums
  .filter(n => n % 2 === 0)
  .map(n => n * 2)
  .reduce((acc, n) => acc + n, 0)
console.log(total)
EOF

$ node chain.ts
12
```

`filter` gives `[2, 4]`, `map` turns that into `[4, 8]`, and `reduce` adds those up to `12`. Each step says what you want rather than how to loop, and the types flow from one step to the next. A hand-written `for` loop can do the same work, but it mutates an accumulator, is easy to get wrong at the boundaries and tells the compiler less. Start with `map`, `filter` and `reduce`, and drop to a loop only when you need to stop early or the logic does not fit.

```mistakes
- **Expecting `map` or `filter` to change the original.** They return a new array and leave the original untouched. Assign the result, or it is lost.
- **Forgetting `reduce`'s initial value.** In `reduce((a, b) => a + b, 0)`, the `0` seeds the accumulator and sets its type. Without it, `reduce` starts from the first element, so an empty array throws a `TypeError` and the accumulator is stuck with the element type.
- **Using the result of `find` without checking.** It is `T | undefined`. Narrow it first, or the compiler stops you. If you force it past the compiler, the crash comes at runtime instead.
- **Writing a `for` loop by habit.** For transform-and-collect work, the array methods are clearer and better typed. Save loops for early exits and for steps that change state as they go.
```

## Practice

```task
id: am-pipeline
title: Filter, map and sum
goal: |
  Work in `~/lab/arrays-and-tuples/methods`. Write `prices.ts` with a `const prices = [5, 12, 3, 20, 8]`. Print, one per line:

  - the prices above `10`, as an array, using `filter`
  - every price multiplied by `2`, as an array, using `map`
  - the total of all prices, using `reduce` with an initial `0`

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
