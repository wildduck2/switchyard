---
id: the-iterator-protocol
title: "The iterator protocol"
summary: "The last lesson borrowed an array's iterator; this one builds one by hand. An iterator is any object with a `next()` method that returns an `IteratorResult` — `{ value, done: false }` while there is more to come, then `{ value: undefined, done: true }` once. This lesson drives an iterator step by step with explicit `next()` calls, reads the two shapes `IteratorResult<T>` can take, writes a class whose `[Symbol.iterator]` returns a fresh hand-rolled iterator, and watches `TS2322` reject a result whose value is the wrong type."
minutes: 26
objectives:
  - "Define an iterator as an object with a `next()` method"
  - "Read the two shapes of `IteratorResult<T>`: not-done and done"
  - "Drive an iterator by hand with repeated `next()` calls"
  - "Write a class whose `[Symbol.iterator]` returns a hand-built iterator"
  - "Read the `TS2322` the compiler gives when a result's value type is wrong"
sources:
  - title: "MDN: The iterator protocol"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols#the_iterator_protocol
  - title: "MDN: Iterator.prototype.next()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Iterator/next
resources:
  - title: "TypeScript lib: IteratorResult"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html#iterable
    kind: reference
    note: "How TypeScript types the protocol: `Iterator<T>` with its `next()`, and the `IteratorResult<T>` union of a yield result and a return result. The types this lesson reads."
  - title: "MDN: Iterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Iterator
    kind: docs
    note: "The runtime object this lesson builds: what `next()` must return and how the consumer reads `done`. Background for writing one yourself."
---

## An iterator is a thing with next()

An **iterable** has `[Symbol.iterator]`; what that method returns is an **iterator**. They are two different objects with two different jobs. The iterator is the one that actually holds the place in the sequence, and its whole interface is a single method: `next()`. Each call to `next()` returns an object describing one step — the `IteratorResult`:

- while the sequence has more, `next()` returns `{ value: <the item>, done: false }`;
- once the sequence is exhausted, it returns `{ value: undefined, done: true }` and keeps returning that.

`done` is the flag the consumer watches. `for...of` calls `next()` over and over, handing you each `value`, and stops the first time `done` is `true`.

## Driving one by hand

To see the protocol with nothing hidden, write an iterator and call `next()` yourself. This `range` returns an iterator that counts from `start` to `end`:

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > manual.ts <<'EOF'
function range(start: number, end: number): Iterator<number> {
  let current = start
  return {
    next(): IteratorResult<number> {
      if (current <= end) {
        const value = current
        current = current + 1
        return { value, done: false }
      }
      return { value: undefined, done: true }
    },
  }
}

const it = range(1, 3)
console.log(it.next())
console.log(it.next())
console.log(it.next())
console.log(it.next())
EOF

$ node manual.ts
{ value: 1, done: false }
{ value: 2, done: false }
{ value: 3, done: false }
{ value: undefined, done: true }
```

Four calls, four results. The first three carry a value with `done: false`; the `current` variable closed over by `next` is the iterator's memory, bumping each time. The fourth call finds `current` past `end`, so it returns `{ value: undefined, done: true }` — and every call after that would too. That `done: true` is the signal a `for...of` loop watches for to stop.

`IteratorResult<number>` is a union of exactly those two shapes. TypeScript's lib declares the not-done case with `done: false` (or omitted) and a `value` of your type, and the done case with `done: true`. You return whichever fits the step.

```quiz
id: itp-result-shape
question: "What does an iterator's `next()` return while the sequence still has items?"
options:
  - text: "`{ value: <item>, done: false }`"
    correct: true
  - "Just the item itself"
  - "`{ value: <item>, done: true }`"
  - "`undefined` until the end, then the item"
explain: "Each `next()` returns an `IteratorResult`: `{ value, done: false }` while items remain, then `{ value: undefined, done: true }` once exhausted. The consumer reads `value` and stops when `done` becomes `true`."
```

## An iterable class with its own iterator

Put the two halves together: a class is iterable (it has `[Symbol.iterator]`), and that method returns a freshly-built iterator (an object with `next()`). Because the iterator is built inside the method, each `for...of` starts a new, independent walk:

```console runnable
$ cat > countdown.ts <<'EOF'
class Countdown {
  private from: number
  constructor(from: number) {
    this.from = from
  }
  [Symbol.iterator](): Iterator<number> {
    let n = this.from
    return {
      next(): IteratorResult<number> {
        if (n > 0) {
          const value = n
          n = n - 1
          return { value, done: false }
        }
        return { value: undefined, done: true }
      },
    }
  }
}

for (const n of new Countdown(3)) {
  console.log(n)
}
EOF

$ node countdown.ts
3
2
1
```

The `[Symbol.iterator]()` method declares a fresh `let n` and returns an object whose `next` counts it down. `for...of` called the method once to get that iterator, then called `next()` until `done` — printing `3`, `2`, `1`. Notice the constructor uses `this.from = from`, not a `private from: number` *parameter property*: a parameter property is non-erasable syntax that `node` cannot run directly, so an explicit field keeps the file runnable under plain `node`.

## The compiler checks the result's value

Because you named the return type `IteratorResult<number>`, the compiler holds you to it. Return a result whose `value` is the wrong type and it stops you:

```console runnable
$ cat > badvalue.ts <<'EOF'
function broken(): Iterator<number> {
  return {
    next(): IteratorResult<number> {
      return { value: "oops", done: false }
    },
  }
}
EOF

$ tsc --noEmit badvalue.ts
badvalue.ts(4,7): error TS2322: Type '{ value: string; done: false; }' is not assignable to type 'IteratorResult<number, any>'.
  Types of property 'value' are incompatible.
    Type 'string' is not assignable to type 'number'.
```

`TS2322` names the mismatch exactly: a `string` value where the iterator promised `number`. The nested lines walk you down to the offending property, `value`. This is the payoff of typing the iterator — the `Iterator<number>` annotation makes the compiler guarantee every item really is a `number`.

```quiz
id: itp-done-flag
question: "A `for...of` loop over your iterator never stops. Which bug is most likely?"
options:
  - text: "`next()` never returns `done: true` — it keeps returning `done: false`"
    correct: true
  - "`next()` returns the value without wrapping it in an object"
  - "The class is missing a constructor"
  - "`[Symbol.iterator]` returns the wrong value type"
explain: "`for...of` stops only when it sees `done: true`. An iterator whose `next()` always returns `done: false` describes an endless sequence, so the loop runs forever. Make sure the terminal case returns `{ value: undefined, done: true }`."
```

```mistakes
- **Returning the value instead of a result object.** `next()` must return `{ value, done }`, not the bare value. A consumer reads `.value` and `.done` off the result; a bare number has neither.
- **Forgetting the `done: true` case.** An iterator whose `next()` never reports `done: true` is infinite. `for...of` and spread will run forever (or fill memory).
- **Reusing one iterator across two loops.** A single iterator holds one position. If `[Symbol.iterator]` returns the *same* iterator twice, the second `for...of` finds it already exhausted. Build a fresh iterator inside the method each call.
- **Using a parameter property in a file you run with `node`.** `constructor(private from: number)` is non-erasable; `node file.ts` throws. Use an explicit field and `this.from = from`, or run it with `tsx`.
```

## Practice

```task
id: itp-manual-evens
title: Hand-write an iterator of evens
goal: |
  Work in `~/lab/iterators-and-generators`. Write `evens.ts` with a function `evens(count: number): Iterator<number>` that returns a hand-built iterator yielding the first `count` even numbers starting at `2` (`2, 4, 6, ...`). Its `next()` must return `{ value, done: false }` while numbers remain and `{ value: undefined, done: true }` after.

  Then drive it by hand: create `const it = evens(3)` and print four `it.next()` calls. The output must be exactly:

  ```
  { value: 2, done: false }
  { value: 4, done: false }
  { value: 6, done: false }
  { value: undefined, done: true }
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Keep two closure variables: how many you have produced, and the next even number.'
  - 'Return `{ value, done: false }` while the count is not reached, else `{ value: undefined, done: true }`.'
  - 'Type the method `next(): IteratorResult<number>`.'
checks:
  - name: Driving it by hand prints the three results then done
    run: cd /home/learner/lab/iterators-and-generators && node evens.ts
    expect: |
      { value: 2, done: false }
      { value: 4, done: false }
      { value: 6, done: false }
      { value: undefined, done: true }
  - name: It uses a next method
    run: cd /home/learner/lab/iterators-and-generators && grep -qE 'next\(\)' evens.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > evens.ts <<'EOF'
  function evens(count: number): Iterator<number> {
    let made = 0
    let value = 2
    return {
      next(): IteratorResult<number> {
        if (made < count) {
          const current = value
          made = made + 1
          value = value + 2
          return { value: current, done: false }
        }
        return { value: undefined, done: true }
      },
    }
  }

  const it = evens(3)
  console.log(it.next())
  console.log(it.next())
  console.log(it.next())
  console.log(it.next())
  EOF
  node evens.ts
```

```task
id: itp-class-iterator
title: An iterable class with a hand-built iterator
goal: |
  Still in `~/lab/iterators-and-generators`, write `repeat.ts` with a class `Repeat` whose constructor takes a `word: string` and a `times: number` (use explicit fields and `this.word = word`, not parameter properties). Give it a `[Symbol.iterator]()` that returns a hand-built iterator yielding `word` exactly `times` times.

  Loop `new Repeat("hi", 3)` with `for...of` and print each. The output must be exactly:

  ```
  hi
  hi
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Store `word` and `times` as explicit fields set in the constructor.'
  - 'In `[Symbol.iterator]()`, keep a `let left = this.times` counter the returned `next()` decrements.'
  - 'Return `{ value: this.word, done: false }` while `left > 0`, else `{ value: undefined, done: true }`.'
checks:
  - name: It prints the word the right number of times
    run: cd /home/learner/lab/iterators-and-generators && node repeat.ts
    expect: |
      hi
      hi
      hi
  - name: It is iterable and avoids parameter properties
    run: cd /home/learner/lab/iterators-and-generators && grep -qE '\[Symbol.iterator\]' repeat.ts && grep -qE 'this.word = word' repeat.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > repeat.ts <<'EOF'
  class Repeat {
    private word: string
    private times: number
    constructor(word: string, times: number) {
      this.word = word
      this.times = times
    }
    [Symbol.iterator](): Iterator<string> {
      let left = this.times
      const word = this.word
      return {
        next(): IteratorResult<string> {
          if (left > 0) {
            left = left - 1
            return { value: word, done: false }
          }
          return { value: undefined, done: true }
        },
      }
    }
  }

  for (const w of new Repeat("hi", 3)) {
    console.log(w)
  }
  EOF
  node repeat.ts
```
