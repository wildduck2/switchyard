---
id: the-iterator-protocol
title: "The iterator protocol"
summary: "The-iterable-protocol lesson borrowed an array's iterator, and this lesson builds one by hand. An iterator is any object with a `next()` method that returns an `IteratorResult`. That result is `{ value, done: false }` while there is more to come, and `{ value: undefined, done: true }` at the end. This lesson drives an iterator step by step with explicit `next()` calls and reads the two shapes that `IteratorResult<T>` can take. It writes a class whose `[Symbol.iterator]` returns a new hand-built iterator, then shows `TS2322` rejecting a result whose value has the wrong type."
minutes: 26
objectives:
  - "Define an iterator as an object with a `next()` method"
  - "Read the two shapes of `IteratorResult<T>`, one for a step with a value and one for the end"
  - "Drive an iterator by hand with repeated `next()` calls"
  - "Write a class whose `[Symbol.iterator]` returns a hand-built iterator"
  - "Read the `TS2322` error that the compiler gives when the type of a result's value is wrong"
sources:
  - title: "MDN: Iteration Protocols (The Iterator Protocol)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols#the_iterator_protocol
  - title: "MDN: Iteration Protocols (Basic Iterator)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols#basic_iterator
resources:
  - title: "TypeScript Source: lib.es2015.iterable.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es2015.iterable.d.ts
    kind: reference
    note: "The library file that declares `Iterator<T, TReturn, TNext>`, `IteratorYieldResult`, `IteratorReturnResult` and the `IteratorResult` union that this lesson reads. The yield result has `done?: false`, and the return result has `done: true`."
  - title: "MDN: Iterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Iterator
    kind: docs
    note: "The page for the `Iterator` class that every built-in iterator inherits from. It defines an iterator as an object with a `next()` method that returns an iterator result object, and it lists helper methods such as `map` and `take` that built-in iterators have and a hand-built object literal does not."
---

## An iterator is an object with `next()`

An iterable has `[Symbol.iterator]`, and what that method returns is an *iterator*. They are two different objects with two different jobs. The iterator is the one that holds the current place in the sequence, and its whole interface is a single method, `next()`. Each call to `next()` returns an object that describes one step, called the `IteratorResult`:

- While the sequence has more items, `next()` returns `{ value: <the item>, done: false }`.
- Once the sequence is used up, it returns `{ value: undefined, done: true }`, and it keeps returning that.

`done` is the flag that the consumer watches. `for...of` calls `next()` again and again, gives you each `value` and stops the first time `done` is `true`.

## Driving one by hand

To see the protocol with nothing hidden, write an iterator and call `next()` yourself. This `range` function returns an iterator that counts from `start` to `end`:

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

Four calls give four results. The first three carry the values `1`, `2` and `3` with `done: false`. The `current` variable that `next` closes over is the iterator's memory, and it goes up by one on each call. The fourth call finds `current` past `end`, so it returns `{ value: undefined, done: true }`, and every later call would do the same. That `done: true` is the signal that tells a `for...of` loop to stop.

`IteratorResult<number>` is a union of those two shapes. The TypeScript library declares the step with a value as `IteratorYieldResult`, where `done` is `false` or left out and `value` has your type. It declares the end as `IteratorReturnResult`, where `done` is `true`. You return whichever one fits the step.

```quiz
id: itp-result-shape
question: "What does an iterator's `next()` return while the sequence still has items?"
options:
  - text: "`{ value: <item>, done: false }`, because the result wraps the item with a flag that says more may follow"
    correct: true
  - "The item itself, because the consumer only needs the value"
  - "`{ value: <item>, done: true }`, because each item is done once it is returned"
  - "`undefined` until the end and then the item, because the iterator returns everything at once"
explain: "Each `next()` returns an `IteratorResult`. It is `{ value, done: false }` while items remain, and `{ value: undefined, done: true }` once the sequence is used up. The consumer reads `value` and stops when `done` becomes `true`."
```

## An iterable class with its own iterator

Now put the two halves together. A class is iterable because it has `[Symbol.iterator]`, and that method returns a newly built iterator, an object with `next()`. Because the iterator is built inside the method, each `for...of` starts a new walk of its own:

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

The `[Symbol.iterator]()` method declares a new `let n` and returns an object whose `next` counts it down. `for...of` called the method once to get that iterator, then called `next()` until `done` was `true`, printing `3`, `2` and `1`. The constructor uses `this.from = from` instead of a parameter property such as `constructor(private from: number)`. Node runs TypeScript by removing the types only, and a parameter property is syntax that generates code, so `node` stops with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`. An explicit field keeps the file runnable with plain `node`.

## The compiler checks the result's value

Because you named the return type `IteratorResult<number>`, the compiler holds you to it. Return a result whose `value` has the wrong type, and it stops you:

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

The position `(4,7)` points at the `return` on line 4. `TS2322` names the mismatch, a `string` value where the iterator promised a `number`. The target type reads `IteratorResult<number, any>`, because the second type parameter is the type of the final return value, and it defaults to `any`. The nested lines lead you down to the property that is wrong, `value`. That is what typing the iterator buys you. The `Iterator<number>` annotation makes the compiler check that every item is a `number`.

```quiz
id: itp-done-flag
question: "A `for...of` loop over your iterator never stops. Which bug is most likely?"
options:
  - text: "`next()` never returns `done: true`, because the loop stops only when it sees that flag"
    correct: true
  - "`next()` returns the bare value, because the loop keeps waiting for a result object"
  - "The class has no constructor, because the loop cannot start without one"
  - "`[Symbol.iterator]` returns the wrong value type, because a type mismatch makes the loop repeat"
explain: "`for...of` stops only when it sees `done: true`. An iterator whose `next()` always returns `done: false` describes an endless sequence, so the loop runs forever. Make sure the final case returns `{ value: undefined, done: true }`."
```

```mistakes
- **Returning the value instead of a result object.** `next()` must return `{ value, done }`, not the bare value. A consumer reads `.value` and `.done` from the result, and a bare number has neither.
- **Forgetting the `done: true` case.** An iterator whose `next()` never reports `done: true` is infinite. A `for...of` loop over it runs forever, and a spread keeps collecting values until the process runs out of memory.
- **Reusing one iterator across two loops.** A single iterator holds one position. If `[Symbol.iterator]` returns the same iterator twice, the second `for...of` finds it already used up. Build a new iterator inside the method on each call.
- **Using a parameter property in a file you run with `node`.** `constructor(private from: number)` generates code, so `node file.ts` stops with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` before it runs. Use an explicit field and `this.from = from`, or run the file with `tsx`.
```

## Practice

```task
id: itp-manual-evens
title: Hand-write an iterator of evens
goal: |
  Work in `~/lab/iterators-and-generators`. Write `evens.ts` with two parts:

  - A function `evens(count: number): Iterator<number>` that returns a hand-built iterator over the first `count` even numbers, starting at `2`. Its `next()` returns `{ value, done: false }` while numbers remain and `{ value: undefined, done: true }` after that.
  - The iterator `const it = evens(3)`, and four `console.log(it.next())` calls.

  The output of `node evens.ts` must be exactly:

  ```
  { value: 2, done: false }
  { value: 4, done: false }
  { value: 6, done: false }
  { value: undefined, done: true }
  ```

  A second check looks for `next()` in `evens.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Keep two variables in the closure, one for how many numbers you have made and one for the next even number.'
  - 'Return `{ value, done: false }` until the count is reached, and `{ value: undefined, done: true }` after that.'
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
  Work in `~/lab/iterators-and-generators`. Write `repeat.ts` with two parts:

  - A class `Repeat` whose constructor takes a `word: string` and a `times: number`. It stores them in explicit fields with `this.word = word` and `this.times = times`, not with parameter properties. Its `[Symbol.iterator]()` returns a hand-built iterator that produces `word` exactly `times` times.
  - A `for...of` loop over `new Repeat("hi", 3)` that prints each value.

  The output of `node repeat.ts` must be exactly:

  ```
  hi
  hi
  hi
  ```

  A second check looks for `[Symbol.iterator]` and `this.word = word` in `repeat.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Store `word` and `times` in explicit fields that the constructor sets.'
  - 'In `[Symbol.iterator]()`, keep a `let left = this.times` counter that the returned `next()` counts down.'
  - 'Return `{ value: this.word, done: false }` while `left > 0`, else `{ value: undefined, done: true }`.'
checks:
  - name: It prints the word the right number of times
    run: cd /home/learner/lab/iterators-and-generators && node repeat.ts
    expect: |
      hi
      hi
      hi
  - name: It is iterable and uses explicit fields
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
