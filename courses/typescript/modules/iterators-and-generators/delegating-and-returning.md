---
id: delegating-and-returning
title: "Delegating and returning"
summary: "Two more pieces finish the generator picture. `yield*` delegates to another iterable — a generator, an array, even a string — splicing all of its values into the current sequence, which is how you compose generators out of smaller ones. And a generator can `return` a value: it rides out as the final result's `value` with `done: true`, where `yield*` can capture it, but `for...of` and spread quietly drop it. This lesson shows both, and the one surprise that trips people — why the return value vanishes from a loop."
minutes: 24
objectives:
  - "Splice one iterable into another with `yield*`"
  - "Delegate to a generator, an array and a string with the same operator"
  - "End a generator with a `return` value and read it off the `done: true` result"
  - "Capture a delegated generator's return value as the result of `yield*`"
  - "Explain why `for...of` and spread ignore the return value"
sources:
  - title: "MDN: yield*"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield*
  - title: "MDN: Generator.prototype.return()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator/return
resources:
  - title: "MDN: Generator.prototype.next()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator/next
    kind: docs
    note: "Where the generator's `return` value surfaces: the `value` of the final `{ done: true }` result. The runtime reference for the second half of this lesson."
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
    kind: reference
    note: "How the compiler types the return value — the `R` in `Generator<Y, R, N>` — which the module's final lesson reads in full."
---

## yield* splices in another iterable

A single `yield` produces one value. `yield*` — with a star — takes a whole iterable and yields *every* value from it, one after another, as if you had written them out. It delegates. And it does not care what kind of iterable you give it: another generator, an array, a string all work, because all three satisfy the iterable protocol from this module's first lesson.

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > delegate.ts <<'EOF'
function* letters() {
  yield "a"
  yield "b"
}

function* both() {
  yield* letters()
  yield* [10, 20]
  yield* "hi"
}

console.log([...both()])
EOF

$ node delegate.ts
[ 'a', 'b', 10, 20, 'h', 'i' ]
```

`both` yielded nothing of its own — it delegated three times. `yield* letters()` spliced in `"a"` and `"b"`; `yield* [10, 20]` spliced in the array's elements; `yield* "hi"` spliced in the string's characters. The result is one flat sequence. This is how you build a big generator out of small ones without manually looping and re-yielding each: `yield*` is the composition operator for sequences.

```quiz
id: dr-yield-star
question: "What is the difference between `yield xs` and `yield* xs` when `xs` is an array?"
options:
  - text: "`yield xs` produces the array itself as one value; `yield* xs` produces each element of the array in turn"
    correct: true
  - "They are identical"
  - "`yield* xs` produces the array; `yield xs` produces each element"
  - "`yield* xs` only works on generators, not arrays"
explain: "`yield xs` yields the single value `xs` (the whole array). `yield* xs` delegates to the array's iterator and yields its elements one by one. `yield*` works on any iterable — generators, arrays, strings, Maps, Sets."
```

## A generator can return a value

Everything so far used `yield`. A generator may also `return` — and that value is different from a yielded one. It becomes the `value` of the **final** result, the one with `done: true`. Drive a generator by hand to see it, then loop the same generator:

```console runnable
$ cat > returnval.ts <<'EOF'
function* withReturn() {
  yield 1
  yield 2
  return "done"
}

const g = withReturn()
console.log(g.next())
console.log(g.next())
console.log(g.next())

for (const x of withReturn()) {
  console.log(x)
}
console.log([...withReturn()])
EOF

$ node returnval.ts
{ value: 1, done: false }
{ value: 2, done: false }
{ value: 'done', done: true }
1
2
[ 1, 2 ]
```

The manual `next()` calls show it plainly: `1` and `2` come out with `done: false`, and then `"done"` arrives as the `value` of the `done: true` result. But look at the loop and the spread below — they printed `1` and `2`, and the array is `[ 1, 2 ]`. **The return value is nowhere in them.** `for...of` and spread stop *at* `done: true` and never take that final `value`. The return is for the code driving the iterator directly, not for a loop. This is the one genuine surprise about generator returns: a value you `return` is invisible to the ordinary ways of consuming a generator.

## yield* captures the return

So where is a return value actually useful? `yield*` captures it. When you delegate to a generator that returns, the `yield*` *expression itself* evaluates to that returned value, while the yielded values flow through:

```console runnable
$ cat > capture.ts <<'EOF'
function* inner() {
  yield 1
  return "inner-result"
}

function* outer() {
  const result = yield* inner()
  console.log("inner returned:", result)
  yield 2
}

console.log([...outer()])
EOF

$ node capture.ts
inner returned: inner-result
[ 1, 2 ]
```

Reading the order: spreading `outer()` drove it. `yield* inner()` passed `1` straight through, then `inner` hit `return "inner-result"` — which `done: true` ended the delegation and handed `"inner-result"` to the `yield*` expression, so `result` got it and the `console.log` fired. Then `outer` yielded `2`. The spread collected only the yielded values, `[ 1, 2 ]`, exactly as before. So a generator's return value is a private channel between it and a `yield*` that delegates to it — a way for a sub-generator to report a summary without putting it in the stream.

```quiz
id: dr-return-loop
question: "A generator ends with `return 42`. You collect it with `[...gen()]`. Is `42` in the array?"
options:
  - text: "No — spread and `for...of` stop at `done: true` and never include the return value"
    correct: true
  - "Yes, it is the last element"
  - "Yes, but only if you use `for...of`, not spread"
  - "It throws, because a generator cannot both yield and return"
explain: "The return value is the `value` of the `done: true` result. `for...of` and spread end the moment they see `done: true`, so they never take that value. You read a generator's return by driving `next()` yourself, or by capturing it as the result of a `yield*`."
```

```mistakes
- **Expecting the return value in a `for...of` loop.** It is never there. A loop takes only yielded values and stops at `done: true`. Read the return with manual `next()` or capture it via `yield*`.
- **Writing `yield* gen` to get the return value into the stream.** `yield*` yields the delegate's *yielded* values and gives you its return as the expression's value, not as another yielded item. Assign it: `const r = yield* gen()`.
- **Using `yield* value` on a non-iterable.** `yield* 42` throws — `yield*` needs an iterable. Numbers and plain objects are not iterable; wrap them or use plain `yield`.
- **Thinking `return` in a generator stops yielding abruptly like a thrown error.** It ends the sequence cleanly with `done: true`. Values yielded before it still come out in order.
```

## Practice

```task
id: dr-flatten
title: Flatten groups with yield*
goal: |
  Work in `~/lab/iterators-and-generators`. Write `flatten.ts` with a generator `function* flatten(groups: number[][])` that loops the outer array and `yield*`s each inner array, producing one flat sequence. Spread `flatten([[1, 2], [3], [4, 5]])` into an array and print it.

  The output must be exactly:

  ```
  [ 1, 2, 3, 4, 5 ]
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Loop the outer array with `for (const group of groups)`.'
  - 'Inside the loop, delegate to each inner array: `yield* group`.'
  - 'Spread the result: `console.log([...flatten([[1, 2], [3], [4, 5]])])`.'
checks:
  - name: It flattens the groups in order
    run: cd /home/learner/lab/iterators-and-generators && node flatten.ts
    expect: "[ 1, 2, 3, 4, 5 ]"
  - name: It uses yield* to delegate
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'yield\* group' flatten.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > flatten.ts <<'EOF'
  function* flatten(groups: number[][]) {
    for (const group of groups) {
      yield* group
    }
  }

  console.log([...flatten([[1, 2], [3], [4, 5]])])
  EOF
  node flatten.ts
```

```task
id: dr-return-count
title: Read a generator's return value
goal: |
  Still in `~/lab/iterators-and-generators`, write `tally.ts` with a generator `function* tally()` that yields the strings `"a"` and `"b"`, then `return`s the number `2` (how many it yielded). Drive it by hand with three `next()` calls and print each result, so the final return shows up on the `done: true` result.

  The output must be exactly:

  ```
  { value: 'a', done: false }
  { value: 'b', done: false }
  { value: 2, done: true }
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Yield the two strings, then `return 2` at the end.'
  - 'Drive it with `const g = tally()` and three `console.log(g.next())` calls.'
  - 'The return value appears only on the third `next()`, as the `done: true` result.'
checks:
  - name: The return value rides out on the done:true result
    run: cd /home/learner/lab/iterators-and-generators && node tally.ts
    expect: |
      { value: 'a', done: false }
      { value: 'b', done: false }
      { value: 2, done: true }
  - name: It returns a value from the generator
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'return 2' tally.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > tally.ts <<'EOF'
  function* tally() {
    yield "a"
    yield "b"
    return 2
  }

  const g = tally()
  console.log(g.next())
  console.log(g.next())
  console.log(g.next())
  EOF
  node tally.ts
```
