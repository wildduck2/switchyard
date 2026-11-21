---
id: delegating-and-returning
title: "Delegating and returning"
summary: "Two more pieces finish the generator picture. `yield*` delegates to another iterable, such as a generator, an array or a string, and splices all of its values into the current sequence, which is how you build generators out of smaller ones. A generator can also `return` a value. It comes out as the `value` of the final result, the one with `done: true`, where `yield*` can capture it, but `for...of` and spread drop it without a word. This lesson shows both, and explains why the return value disappears from a loop, the part that surprises most people."
minutes: 24
objectives:
  - "Splice one iterable into another with `yield*`"
  - "Delegate to a generator, an array and a string with the same operator"
  - "End a generator with a `return` value and read it from the `done: true` result"
  - "Capture a delegated generator's return value as the result of `yield*`"
  - "Explain why `for...of` and spread ignore the return value"
sources:
  - title: "MDN: yield*"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/yield*
  - title: "MDN: Generator.prototype.next()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator/next
resources:
  - title: "MDN: Generator.prototype.return()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Generator/return
    kind: docs
    note: "The method that finishes a generator from outside, as if a `return` statement ran where the generator is paused. In the usual case `g.return(value)` gives `{ value, done: true }`, and every later `next()` gives `{ value: undefined, done: true }`."
  - title: "TypeScript Release Notes: TypeScript 3.6 (Stricter Generators)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-6.html#stricter-generators
    kind: reference
    note: "The release that taught TypeScript to tell yielded values from returned ones. Its first example checks `curr.done` and then reads `curr.value` as the returned `string`, the `TReturn` type that the typing-generators lesson reads in full."
---

## `yield*` splices in another iterable

A single `yield` produces one value. `yield*`, with a star, takes a whole iterable and yields every value from it, one after another, as if you had written them out. This is called delegating. It works with any kind of iterable, so another generator, an array and a string all work, because all three satisfy the iterable protocol from the-iterable-protocol lesson.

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

`both` yielded nothing of its own. It delegated three times. `yield* letters()` spliced in `'a'` and `'b'`, `yield* [10, 20]` spliced in the elements of the array, and `yield* "hi"` spliced in the characters of the string. The result is the one flat array that Node printed. This is how you build a big generator out of small ones without writing a loop that yields each value again. `yield*` joins sequences together.

```quiz
id: dr-yield-star
question: "What is the difference between `yield xs` and `yield* xs` when `xs` is an array?"
options:
  - text: "`yield xs` produces the whole array as one value, and `yield* xs` produces each element in turn, because the star delegates to the array's iterator"
    correct: true
  - "They are the same, because the star is optional"
  - "`yield* xs` produces the whole array and `yield xs` produces each element, because the star groups the values"
  - "`yield* xs` fails on an array, because the star works only on generators"
explain: "`yield xs` yields the single value `xs`, the whole array. `yield* xs` delegates to the array's iterator and yields its elements one by one. `yield*` works on any iterable, such as generators, arrays, strings, maps and sets."
```

## A generator can return a value

Everything so far used `yield`. A generator may also `return`, and that value is different from a yielded one. It becomes the `value` of the final result, the one with `done: true`. Drive a generator by hand to see it, then loop over a new copy of the same generator and spread a third:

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

The manual `next()` calls on the first three lines show it. `1` and `2` come out with `done: false`, and then `'done'` arrives as the `value` of the `done: true` result. Now look at the loop and the spread. The loop printed `1` and `2`, and the spread made the array `[ 1, 2 ]`. The return value is in neither of them. `for...of` and spread stop at `done: true` and never take that final `value`. The return value is for the code that drives the iterator directly, not for a loop. That is the surprise about generator returns. A value that you `return` is invisible to the ordinary ways of consuming a generator.

## `yield*` captures the return value

So where is a return value useful? `yield*` captures it. When you delegate to a generator that returns a value, the `yield*` expression itself evaluates to that value, while the yielded values pass through:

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

Follow the order. Spreading `outer()` drove it. `yield* inner()` passed `1` straight through, and then `inner` reached `return "inner-result"`. That `done: true` result ended the delegation and gave `"inner-result"` to the `yield*` expression, so `result` received it and the `console.log` printed the first line. Then `outer` yielded `2`. The spread collected only the yielded values, so the second line is `[ 1, 2 ]`, the same as before. So the return value of a generator is a private channel between it and a `yield*` that delegates to it. A smaller generator can use it to report a summary without putting that summary in the sequence.

```quiz
id: dr-return-loop
question: "A generator ends with `return 42`. You collect it with `[...gen()]`. Is `42` in the array?"
options:
  - text: "No, because spread and `for...of` stop at `done: true` and never include the return value"
    correct: true
  - "Yes, because the return value is the last element"
  - "Only with `for...of`, because spread skips the final result"
  - "Neither, because the call throws when a generator both yields and returns"
explain: "The return value is the `value` of the `done: true` result. `for...of` and spread end as soon as they see `done: true`, so they never take that value. You read the return value of a generator by calling `next()` yourself, or by capturing it as the result of a `yield*`."
```

```mistakes
- **Expecting the return value in a `for...of` loop.** It is never there. A loop takes only yielded values and stops at `done: true`. Read the return value with your own `next()` calls, or capture it with `yield*`.
- **Writing `yield* gen()` to put the return value into the sequence.** `yield*` yields the values that the delegate yields, and gives you its return value as the value of the expression, not as another yielded item. Assign it, as in `const r = yield* gen()`.
- **Using `yield*` on a value that is not iterable.** `yield* 42` is error `TS2488`, because the type `42` has no `[Symbol.iterator]()` method. Forced past the compiler with `as any`, it throws `TypeError: number 42 is not iterable`. Wrap the value in an array, or use a plain `yield`.
- **Thinking that `return` in a generator stops it like a thrown error.** It ends the sequence normally, with `done: true`. Values yielded before it still come out in order.
```

## Practice

```task
id: dr-flatten
title: Flatten groups with yield*
goal: |
  Work in `~/lab/iterators-and-generators`. Write `flatten.ts` with two parts:

  - A generator `function* flatten(groups: number[][])` that loops over the outer array and delegates to each inner array with `yield* group`, producing one flat sequence.
  - A `console.log` that prints `flatten([[1, 2], [3], [4, 5]])` spread into an array.

  The output of `node flatten.ts` must be exactly:

  ```
  [ 1, 2, 3, 4, 5 ]
  ```

  A second check looks for `yield* group` in `flatten.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Loop over the outer array with `for (const group of groups)`.'
  - 'Inside the loop, delegate to each inner array with `yield* group`.'
  - 'Spread the result with `console.log([...flatten([[1, 2], [3], [4, 5]])])`.'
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
  Work in `~/lab/iterators-and-generators`. Write `tally.ts` with two parts:

  - A generator `function* tally()` that yields the strings `"a"` and `"b"`, then ends with `return 2`, the number of values it yielded.
  - The generator object `const g = tally()`, and three `console.log(g.next())` calls, so that the return value shows up on the `done: true` result.

  The output of `node tally.ts` must be exactly:

  ```
  { value: 'a', done: false }
  { value: 'b', done: false }
  { value: 2, done: true }
  ```

  A second check looks for `return 2` in `tally.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Yield the two strings, then `return 2` at the end.'
  - 'Drive it with `const g = tally()` and three `console.log(g.next())` calls.'
  - 'The return value appears only on the third `next()`, as the `done: true` result.'
checks:
  - name: The return value is on the done true result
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
