---
id: well-known-symbols
title: "Well-known symbols"
summary: "The language keeps a small set of symbols of its own, the well-known symbols, and reads them from your objects to decide how built-in operations behave. Put a method under `Symbol.iterator`, and `for...of` and spread work on your object. Put one under `Symbol.asyncIterator`, and `for await` works. Put one under `Symbol.hasInstance`, and you control `instanceof`. This lesson implements all three on real objects and watches the built-in syntax use them."
minutes: 26
objectives:
  - "Explain what a well-known symbol is and how the runtime uses it"
  - "Make an object iterable by implementing `[Symbol.iterator]`"
  - "Make an object async-iterable with `[Symbol.asyncIterator]` and `for await`"
  - "Customize `instanceof` with a static `[Symbol.hasInstance]`"
  - "Recognize the `TS2358` error when `instanceof` has a primitive on its left side"
sources:
  - title: "MDN: Symbol (Well-known Symbols)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol#well-known_symbols
  - title: "MDN: Symbol.iterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/iterator
  - title: "MDN: Symbol.hasInstance"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/hasInstance
resources:
  - title: "MDN: Symbol.asyncIterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/asyncIterator
    kind: docs
    note: "The method that `for await...of` calls to get an async iterator from an object. This lesson implements it, and the later module on async iterators and streams builds on it."
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
    kind: reference
    note: "The operator that `Symbol.hasInstance` overrides. By default it checks the prototype chain of the left side, and a static `[Symbol.hasInstance]` method on the right side replaces that check."
---

## Symbols the language itself uses

So far your symbols have been your own keys. The runtime has its own set of symbols, the *well-known symbols*, which it reads from your objects to decide how built-in operations behave. They are static properties of `Symbol`, such as `Symbol.iterator`, `Symbol.asyncIterator`, `Symbol.hasInstance`, `Symbol.toPrimitive` and `Symbol.toStringTag`, and there are a few more. You never create them. You implement methods under them, and the language calls those methods during its own operations.

The most important is `Symbol.iterator`. An object is iterable, which means you can use it with `for...of`, spread `[...x]` and destructuring, if it has a method under the `Symbol.iterator` key that returns an iterator. Implement it and the built-in syntax works on your object:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols/wellknown

$ cd ~/lab/symbols-and-well-known-symbols/wellknown

$ cat > iterable.ts <<'EOF'
class Span {
  start: number
  end: number
  constructor(start: number, end: number) {
    this.start = start
    this.end = end
  }
  [Symbol.iterator](): Iterator<number> {
    let n = this.start
    const end = this.end
    return {
      next(): IteratorResult<number> {
        return n <= end ? { value: n++, done: false } : { value: undefined, done: true }
      },
    }
  }
}

const s = new Span(1, 4)
for (const n of s) {
  console.log(n)
}
console.log([...s])
EOF

$ node iterable.ts
1
2
3
4
[ 1, 2, 3, 4 ]
```

`Span` is not an array, yet the `for...of` loop prints `1` to `4`, one per line, and spread collects `[ 1, 2, 3, 4 ]`. Nothing about `for...of` needs an array. It looks up `[Symbol.iterator]`, calls it and drives the iterator it gets back. [[iterators-and-generators]] covers the iteration protocols in full. The point here is that a well-known symbol is the key the language looks for, and a method under it is how your own type joins in the built-in syntax.

```quiz
id: wks-iterator
question: "What makes an object usable with `for...of`?"
options:
  - text: "A method under the `[Symbol.iterator]` key that returns an iterator, because that is the method the loop calls"
    correct: true
  - "Being an instance of `Array`, because only arrays can be looped"
  - "A numeric `length` property, because the loop counts up to it"
  - "A method named `iterate`, because the loop calls it by name"
explain: "`for...of`, spread and destructuring all look up the well-known symbol `Symbol.iterator` on the value and call it to get an iterator. Any object with that method is iterable, whether or not it is an array. A method named `iterate` or a `length` property does nothing."
```

## Async iteration with `Symbol.asyncIterator`

The asynchronous partner of `Symbol.iterator` is `Symbol.asyncIterator`, which `for await...of` reads. A method under it returns an async iterator, one whose `next()` returns a promise. A generator method marked `async *` is the easiest way to write one:

```console runnable
$ cat > asynciter.ts <<'EOF'
const ticker = {
  async *[Symbol.asyncIterator](): AsyncIterator<string> {
    for (const label of ["ready", "set", "go"]) {
      yield await Promise.resolve(label)
    }
  },
}

async function run(): Promise<void> {
  for await (const tick of ticker) {
    console.log(tick)
  }
}

run()
EOF

$ node asynciter.ts
ready
set
go
```

`for await...of ticker` pulls each value, waits for it and prints `ready`, `set` and `go` in order. The loop sits inside the `async` function `run` because this file has no `import` or `export`. At the top level of such a file, `tsc` reports `TS1431`, which says that `for await` is allowed at the top level only in a module and suggests adding `export {}`. Streams use the same method to deliver chunks of data over time, and [[async-iterators-and-streams]] builds it into real input and output.

## Customizing `instanceof` with `Symbol.hasInstance`

A static method under `Symbol.hasInstance` replaces what `x instanceof C` means. Instead of walking the prototype chain, `instanceof` calls your method and uses the boolean it returns. Here a class decides membership with a runtime test instead of by construction:

```console runnable
$ cat > haseven.ts <<'EOF'
class EvenNumber {
  static [Symbol.hasInstance](value: unknown): boolean {
    return typeof value === "number" && value % 2 === 0
  }
}

function isEven(value: unknown): boolean {
  return value instanceof EvenNumber
}

console.log(isEven(4))
console.log(isEven(7))
console.log(isEven("x"))
EOF

$ node haseven.ts
true
false
false
```

`isEven(4)` is `true`, `isEven(7)` is `false` and `isEven("x")` is `false`. The `Symbol.hasInstance` method decides every answer, and no instance of `EvenNumber` exists anywhere. Notice that the left side of `instanceof` is a parameter typed `unknown`. That is on purpose. The compiler's check for `instanceof` wants the left side to be an object or `unknown`, and a plain primitive on the left is a type error, even though the runtime handles it:

```console
$ cat > bad.ts <<'EOF'
class EvenNumber {
  static [Symbol.hasInstance](value: unknown): boolean {
    return typeof value === "number" && value % 2 === 0
  }
}
console.log(4 instanceof EvenNumber)
EOF

$ tsc --noEmit bad.ts
bad.ts(6,13): error TS2358: The left-hand side of an 'instanceof' expression must be of type 'any', an object type or a type parameter.
```

The position `(6,13)` points at the `4`, and the error is `TS2358`. Giving `instanceof` a primitive directly fails the compiler's check. Passing the value through an `unknown` parameter, as `isEven` does, satisfies the check and keeps the same runtime behavior.

```quiz
id: wks-hasinstance
question: "What does a static `[Symbol.hasInstance]` method on a class do?"
options:
  - text: "It replaces the behavior of `instanceof` for that class, because `instanceof` uses the boolean that the method returns"
    correct: true
  - "It runs when the class is constructed, because it checks each new instance"
  - "It makes the class iterable, because it lists the instances"
  - "It changes how the class prints, because it supplies the class name"
explain: "`x instanceof C` calls `C[Symbol.hasInstance](x)` when that static method exists, and uses its boolean instead of the default check of the prototype chain. It has nothing to do with construction, iteration or printing."
```

```mistakes
- **Thinking `for...of` needs an array.** It needs `[Symbol.iterator]`, and any object with that method is iterable.
- **Writing `for await` at the top level of a file with no `import` or `export`.** `tsc` reports `TS1431`, because top-level `for await` is allowed only in a module. Add `export {}`, or put the loop in an `async` function as the `ticker` example does.
- **Putting a plain primitive on the left of `instanceof`.** `4 instanceof C` is `TS2358`, even with `Symbol.hasInstance`. Pass the value through a binding typed `unknown` or `any`.
- **Making `[Symbol.hasInstance]` an instance method.** It must be `static`, because `instanceof` reads it from the class, not from an instance. An instance method compiles without an error, but `instanceof` never calls it and falls back to the default prototype check.
```

## Practice

```task
id: wks-iterable
title: Make a class iterable
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/wellknown`. Write `countdown.ts` with two parts:

  - A class `Countdown` with a field `from: number`, set in the constructor with `this.from = from`, and a `[Symbol.iterator]()` method that yields the numbers from `from` down to `1`.
  - A `for...of` loop over `new Countdown(3)` that prints each number.

  The output of `node countdown.ts` must be exactly:

  ```
  3
  2
  1
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/wellknown
hints:
  - 'Assign the field explicitly with `this.from = from`, because `node` cannot run a parameter property.'
  - 'An iterator `next()` returns `{ value, done }`. Count down and return `done: true` when you reach `0`.'
  - 'A generator method `*[Symbol.iterator]()` with `yield` is the shortest form.'
checks:
  - name: The class iterates from 3 down to 1
    run: cd /home/learner/lab/symbols-and-well-known-symbols/wellknown && node countdown.ts
    expect: |
      3
      2
      1
solution: |
  cd ~/lab/symbols-and-well-known-symbols/wellknown
  cat > countdown.ts <<'EOF'
  class Countdown {
    from: number
    constructor(from: number) {
      this.from = from
    }
    *[Symbol.iterator](): Generator<number> {
      for (let n = this.from; n >= 1; n--) {
        yield n
      }
    }
  }

  for (const n of new Countdown(3)) {
    console.log(n)
  }
  EOF
  node countdown.ts
```

```task
id: wks-hasinstance-task
title: Control instanceof with hasInstance
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/wellknown`. Write `nonempty.ts` with three parts:

  - A class `NonEmptyString` with a static method `[Symbol.hasInstance](v: unknown)` that returns `true` only for a string that is not empty.
  - A function `check(v: unknown)` that returns `v instanceof NonEmptyString`.
  - Two `console.log` calls that print `check("hi")` and then `check("")`.

  The output of `node nonempty.ts` must be exactly:

  ```
  true
  false
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/wellknown
hints:
  - 'The static method returns `typeof v === "string" && v.length > 0`.'
  - 'Pass the value through `check(v: unknown)` so that the left side of `instanceof` is not a plain literal.'
  - 'Make the method `static`, because `instanceof` reads it from the class, not from an instance.'
checks:
  - name: instanceof follows the hasInstance rule
    run: cd /home/learner/lab/symbols-and-well-known-symbols/wellknown && node nonempty.ts
    expect: |
      true
      false
solution: |
  cd ~/lab/symbols-and-well-known-symbols/wellknown
  cat > nonempty.ts <<'EOF'
  class NonEmptyString {
    static [Symbol.hasInstance](v: unknown): boolean {
      return typeof v === "string" && v.length > 0
    }
  }

  function check(v: unknown): boolean {
    return v instanceof NonEmptyString
  }

  console.log(check("hi"))
  console.log(check(""))
  EOF
  node nonempty.ts
```
