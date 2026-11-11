---
id: well-known-symbols
title: "Well-known symbols"
summary: "The language keeps a handful of symbols of its own — the well-known symbols — and reads them off your objects to decide how built-in operations behave. Put a method under `Symbol.iterator` and `for...of` and spread work on your object; put one under `Symbol.asyncIterator` and `for await` works; put one under `Symbol.hasInstance` and you control `instanceof`. This lesson implements all three against real objects and watches the built-in syntax pick them up."
minutes: 26
objectives:
  - "Explain what a well-known symbol is and how the runtime uses it"
  - "Make an object iterable by implementing `[Symbol.iterator]`"
  - "Make an object async-iterable with `[Symbol.asyncIterator]` and `for await`"
  - "Customise `instanceof` with a static `[Symbol.hasInstance]`"
  - "Know the `TS2358` caveat when `instanceof` has a primitive left-hand side"
sources:
  - title: "MDN: Well-known symbols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol#well-known_symbols
  - title: "MDN: Symbol.iterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/iterator
  - title: "MDN: Symbol.hasInstance"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/hasInstance
resources:
  - title: "MDN: Symbol.asyncIterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/asyncIterator
    kind: docs
    note: "The hook `for await...of` reads to drive an object asynchronously. This lesson implements it; the module on [[async-iterators-and-streams]] builds on it for real streaming."
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
    kind: reference
    note: "The operator whose behaviour `Symbol.hasInstance` overrides. The default checks the prototype chain; a static `[Symbol.hasInstance]` method replaces that check entirely."
---

## Symbols the language itself uses

So far your symbols have been private keys. The runtime has its own set of symbols — the **well-known symbols** — that it reads off your objects to decide how built-in operations behave. They live as static properties on `Symbol`: `Symbol.iterator`, `Symbol.asyncIterator`, `Symbol.hasInstance`, `Symbol.toPrimitive`, `Symbol.toStringTag`, and a few more. You never create them; you *implement* them. Define a method under one of these keys and you are hooking directly into the language's machinery.

The most important is `Symbol.iterator`. An object is **iterable** — usable with `for...of`, spread `[...x]`, and destructuring — if it has a method under the `Symbol.iterator` key that returns an iterator. Implement it and the built-in syntax lights up:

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

`Span` is not an array, yet `for...of` walks it `1 2 3 4` and spread collects `[ 1, 2, 3, 4 ]`. Nothing about `for...of` is array-specific — it looks for `[Symbol.iterator]`, calls it, and drives the returned iterator. The full iterator/iterable protocol is the subject of [[iterators-and-generators]]; here the point is that a well-known symbol is the hook, and defining a method under it is how you opt your own type into core syntax.

```quiz
id: wks-iterator
question: "What makes an object usable with `for...of`?"
options:
  - text: "A method under the `[Symbol.iterator]` key that returns an iterator"
    correct: true
  - "Being an instance of `Array`"
  - "Having a numeric `length` property"
  - "A method named `iterate`"
explain: "`for...of`, spread and destructuring all look up the well-known symbol `Symbol.iterator` on the value and call it to get an iterator. Any object with that method is iterable, array or not — the name `iterate` or a `length` property does nothing."
```

## Async iteration with Symbol.asyncIterator

The asynchronous twin is `Symbol.asyncIterator`, which `for await...of` reads. A method there returns an async iterator — one whose `next()` returns a promise. A generator method marked `async *` is the easiest way to supply one:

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

`for await...of ticker` pulls each value, awaiting it, and prints `ready set go` in order. The `run()` wrapper is there because `for await` is only legal inside an `async` function — there is no top-level `await` in a plain script. This is the exact mechanism streams use to deliver chunks over time, which [[async-iterators-and-streams]] builds into real I/O.

## Customising instanceof with Symbol.hasInstance

A static method under `Symbol.hasInstance` replaces what `x instanceof C` means. Instead of walking the prototype chain, `instanceof` calls your method and uses its boolean. Here a class decides membership by a runtime test rather than by construction:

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

`isEven(4)` is `true`, `isEven(7)` is `false`, `isEven("x")` is `false` — decided entirely by the `Symbol.hasInstance` method, with no instances of `EvenNumber` anywhere. Notice the left-hand side is wrapped in a function whose parameter is typed `unknown`. That is deliberate: TypeScript's static check for `instanceof` wants the left side to be an object, and a *bare primitive* on the left is a type error even though the runtime handles it fine:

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

`TS2358`. Feeding `instanceof` a primitive directly trips the compiler; routing the value through an `unknown` parameter (as `isEven` does) satisfies it and keeps the runtime behaviour. Worth knowing before you reach for this trick.

```quiz
id: wks-hasinstance
question: "What does a static `[Symbol.hasInstance]` method on a class do?"
options:
  - text: "It replaces the behaviour of `instanceof` for that class with the method's boolean result"
    correct: true
  - "It runs when the class is constructed"
  - "It makes the class iterable"
  - "It customises how the class prints"
explain: "`x instanceof C` calls `C[Symbol.hasInstance](x)` when that static method exists, using its boolean instead of the default prototype-chain check. It has nothing to do with construction, iteration, or printing."
```

```mistakes
- **Thinking `for...of` needs an array.** It needs `[Symbol.iterator]`. Any object with that method is iterable.
- **Using `for await` at the top level.** It is only legal inside an `async` function. Wrap it, as the `ticker` example does.
- **Putting a bare primitive on the left of `instanceof`.** `4 instanceof C` is `TS2358` even with `Symbol.hasInstance`. Route the value through an `unknown` or `any`-typed binding.
- **Making `[Symbol.hasInstance]` an instance method.** It must be `static` — `instanceof` reads it off the constructor, not an instance.
```

## Practice

```task
id: wks-iterable
title: Make a class iterable
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/wellknown`. Write `countdown.ts` with a class `Countdown` holding a `from: number` field (set in the constructor with `this.from = from`), and a `[Symbol.iterator]()` that yields `from` down to `1`. Then `for...of` over `new Countdown(3)` and print each number.

  The output must be exactly:

  ```
  3
  2
  1
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/wellknown
hints:
  - 'Assign the field explicitly: `this.from = from` (no parameter property).'
  - 'The iterator `next()` returns `{ value, done }`; count down and set `done: true` at `0`.'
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
  Still in `~/lab/symbols-and-well-known-symbols/wellknown`, write `nonempty.ts` with a class `NonEmptyString` whose static `[Symbol.hasInstance](v: unknown)` returns `true` only for a non-empty string. Add a function `check(v: unknown)` that returns `v instanceof NonEmptyString`, and print `check("hi")` then `check("")`.

  The output must be exactly:

  ```
  true
  false
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/wellknown
hints:
  - 'The static method returns `typeof v === "string" && v.length > 0`.'
  - 'Route the value through `check(v: unknown)` so the `instanceof` left side is not a bare literal.'
  - 'A static method reads off the class, not an instance.'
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
