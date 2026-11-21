---
id: the-iterable-protocol
title: "The iterable protocol"
summary: "A value is iterable when it has one specific method, `[Symbol.iterator]()`, and that method is what `for...of`, the spread `...` and array destructuring all call behind the scenes. This lesson shows what the method must return and makes a class of your own iterable by writing it. It confirms that arrays, strings, `Map` and `Set` already have the method while a plain object does not. Then it shows the errors that a missing `[Symbol.iterator]` produces, `TS2488` at compile time and `is not iterable` at runtime."
minutes: 25
objectives:
  - "State the one method a value needs to be iterable"
  - "Make a class iterable by giving it a `[Symbol.iterator]` method"
  - "Drive your iterable with `for...of` and the spread operator"
  - "Recognize that arrays, strings, `Map` and `Set` are iterable but a plain object is not"
  - "Read the `TS2488` compile error and the runtime `is not iterable` that a missing method gives"
sources:
  - title: "MDN: Iteration Protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols
  - title: "MDN: Symbol.iterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/iterator
resources:
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
    kind: docs
    note: "The handbook page on iterables, `Symbol.iterator`, the `Iterable` interface and the `for..of` statement, including how `for..of` differs from `for..in`. It is the compiler's view of this lesson."
  - title: "MDN: for...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...of
    kind: reference
    note: "The reference for the loop that consumes any iterable. Its description explains that the loop first calls the `Symbol.iterator` method of the value, then calls `next()` on the iterator it returns until the result has `done: true`."
---

## The one method that makes a loop work

You have written `for (const x of something)` many times. What decides whether `something` is allowed there? It is not its class or an interface that it declares. It is one method, stored under a special key. A value is *iterable* if it has a method whose key is the built-in symbol `Symbol.iterator`. `for...of`, the spread `...` and array destructuring all call that method to start. Nothing else makes a value iterable, and that method is the whole contract.

The method's job is to return an *iterator*, an object that knows how to walk the sequence one step at a time. The-iterator-protocol lesson, next in this module, writes an iterator by hand. For now, the quickest way to make something iterable is to borrow an iterator that already exists. An array has one, so a class that wraps an array can return the array's own iterator.

## Making a class iterable

This small `Bag` class holds items in a private array. The line that matters is `[Symbol.iterator]()`, a computed method name with the symbol in brackets, and it returns the array's iterator:

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > bag.ts <<'EOF'
class Bag<T> {
  private items: T[] = []
  add(item: T): void {
    this.items.push(item)
  }
  [Symbol.iterator](): Iterator<T> {
    return this.items[Symbol.iterator]()
  }
}

const bag = new Bag<string>()
bag.add("ada")
bag.add("linus")

for (const name of bag) {
  console.log(name)
}

console.log([...bag])
EOF

$ node bag.ts
ada
linus
[ 'ada', 'linus' ]
```

The `for...of` loop called `bag[Symbol.iterator]()`, got the array's iterator back and walked it, printing `ada` and then `linus`. The spread `[...bag]` did the same thing. It runs the iterator to the end and collects the values into a new array, which Node prints as `[ 'ada', 'linus' ]`. Neither one knows that `Bag` is a class. They only asked for `[Symbol.iterator]`, and it was there.

The return type `Iterator<T>` is the TypeScript name for an object that walks a sequence of `T` values. You did not have to build one, because `this.items[Symbol.iterator]()` already is one, but naming the type lets the compiler check that your method follows the protocol.

```quiz
id: ip-which-method
question: "What makes a value usable in a `for...of` loop?"
options:
  - text: "A `[Symbol.iterator]()` method that returns an iterator, because that method is what `for...of` calls"
    correct: true
  - "Being an instance of a class that `extends Array`, because only arrays can be looped"
  - "A `.length` property and numeric indexes, because the loop counts through them"
  - "An `Iterable` interface that you import and declare, because the loop checks the declared interface"
explain: "Iterability depends only on the shape of the value at runtime. The single requirement is a method keyed by `Symbol.iterator` that returns an iterator, and `for...of`, spread and destructuring all call it. A `.length` and indexes make a value array-like, which is not the same as iterable."
```

## What iterable looks like to the compiler

TypeScript builds the protocol into its library types. `Iterable<T>` means a value with a `[Symbol.iterator]` method that returns an `Iterator<T>`, and the built-in collections are declared to satisfy it. This file asks at runtime whether a few values have the method:

```console runnable
$ cat > builtins.ts <<'EOF'
console.log(typeof "hi"[Symbol.iterator])
console.log(typeof [1, 2][Symbol.iterator])
console.log(typeof new Map()[Symbol.iterator])
console.log(typeof new Set()[Symbol.iterator])
console.log(typeof ({} as any)[Symbol.iterator])
EOF

$ node builtins.ts
function
function
function
function
undefined
```

A string, an array, a `Map` and a `Set` each report `function`. They all have the method, which is why you can spread a string into characters or loop over a `Map`. The plain object `{}` reports `undefined`, because it has no such method, so it is not iterable. The last line casts the object to `any` only to ask the question at all. Without the cast, `tsc` reports `TS7053`, because the type `{}` has no `[Symbol.iterator]` property, so the compiler would have stopped you first.

## The two errors a missing method gives

Try to loop a plain object and you meet the protocol from the other side. The compiler refuses:

```console runnable
$ cat > notiter.ts <<'EOF'
const point = { x: 1, y: 2 }
for (const v of point) {
  console.log(v)
}
EOF

$ tsc --noEmit notiter.ts
notiter.ts(2,17): error TS2488: Type '{ x: number; y: number; }' must have a '[Symbol.iterator]()' method that returns an iterator.
```

The position `(2,17)` points at `point` after `of`. `TS2488` states the rule in full. To appear after `of`, the value must have a `[Symbol.iterator]()` method. The object does not, so the loop is rejected before it runs. Get past the compiler with `as any`, and the same fact shows up at runtime instead. Node prints the source line and a stack trace, and the line that matters is the error:

```console runnable
$ cat > notiter-run.ts <<'EOF'
const point = { x: 1, y: 2 }
for (const v of point as any) {
  console.log(v)
}
EOF

$ node notiter-run.ts
```
```text
TypeError: point is not iterable
```

The same rule shows up at two moments. The type error is the one you want, because it stops the mistake at compile time. The runtime `TypeError: point is not iterable` is what you get if you silence the compiler and ship the code anyway.

```quiz
id: ip-ts2488
question: "`for (const v of point)`, where `point` is `{ x: 1, y: 2 }`, gives `TS2488`. Which fix does the error point to?"
options:
  - text: "Give the value a `[Symbol.iterator]()` method or loop over something iterable such as `Object.values(point)`, because the loop needs an iterator"
    correct: true
  - "Add a `.length` property to `point`, because the loop counts through indexes"
  - "Cast `point` to `any`, because the error comes only from the type"
  - "Wrap `point` in another object, because the loop needs a nested value"
explain: "`TS2488` means the value has no `[Symbol.iterator]`. The real fix is to make it iterable, or to loop over something that already is, such as the array that `Object.values(point)` returns. Casting to `any` only hides the problem, and the runtime then throws `is not iterable`."
```

```mistakes
- **Confusing array-like with iterable.** A `{ length: 2, 0: "a", 1: "b" }` object has indexes and a length but no `[Symbol.iterator]`, so `for...of` rejects it with `TS2488`. Only a real `[Symbol.iterator]` makes a value iterable.
- **Expecting a plain object to be iterable.** `{}` has no iterator method. Loop `Object.keys`, `Object.values` or `Object.entries` of it. Those return iterable arrays.
- **Writing `[Symbol.iterator]` as a string key.** The key is the symbol `Symbol.iterator`, written in computed property brackets as `[Symbol.iterator]()`. A method named with the string `"Symbol.iterator"` is an ordinary method that `for...of` never calls.
- **Silencing `TS2488` with `as any`.** The cast removes the check, not the cause. The value is still not iterable, and the loop throws `is not iterable` at runtime.
```

## Practice

```task
id: ip-make-iterable
title: Make a class iterable
goal: |
  Work in `~/lab/iterators-and-generators`. Write `deck.ts` with two parts:

  - A class `Deck` with a private `cards: string[]`, a method `add(card: string): void` and a `[Symbol.iterator]()` method that returns the array's own iterator with `return this.cards[Symbol.iterator]()`.
  - A deck with `"ace"`, `"king"` and `"queen"` added, and a `for...of` loop that prints each card on its own line.

  The output of `node deck.ts` must be exactly:

  ```
  ace
  king
  queen
  ```

  A second check looks for `[Symbol.iterator]` in `deck.ts`.
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'The method name is the computed key `[Symbol.iterator]()`, not a string.'
  - 'Return the iterator of the backing array with `return this.cards[Symbol.iterator]()`.'
  - 'Give the method the return type `Iterator<string>`.'
checks:
  - name: It loops the deck in insertion order
    run: cd /home/learner/lab/iterators-and-generators && node deck.ts
    expect: |
      ace
      king
      queen
  - name: It implements the Symbol.iterator method
    run: cd /home/learner/lab/iterators-and-generators && grep -qE '\[Symbol.iterator\]' deck.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > deck.ts <<'EOF'
  class Deck {
    private cards: string[] = []
    add(card: string): void {
      this.cards.push(card)
    }
    [Symbol.iterator](): Iterator<string> {
      return this.cards[Symbol.iterator]()
    }
  }

  const deck = new Deck()
  deck.add("ace")
  deck.add("king")
  deck.add("queen")
  for (const card of deck) {
    console.log(card)
  }
  EOF
  node deck.ts
```

```task
id: ip-spread-iterable
title: Spread an iterable into an array
goal: |
  Work in `~/lab/iterators-and-generators`. Write `collect.ts` with two parts:

  - The same `Deck` class as in `deck.ts`, with a private `cards`, `add` and `[Symbol.iterator]()`.
  - A deck with `"ace"`, `"king"` and `"queen"` added, a plain array `all` made by spreading the deck, and a `console.log` that prints `all`.

  The output of `node collect.ts` must be exactly:

  ```
  [ 'ace', 'king', 'queen' ]
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Spread works on anything iterable, as in `const all = [...deck]`.'
  - 'The spread calls `[Symbol.iterator]()`, the same method that `for...of` uses.'
  - 'Print the array directly with `console.log(all)`.'
checks:
  - name: It spreads the deck into an array
    run: cd /home/learner/lab/iterators-and-generators && node collect.ts
    expect: "[ 'ace', 'king', 'queen' ]"
  - name: It uses the spread operator
    run: cd /home/learner/lab/iterators-and-generators && grep -qE '\[\.\.\.' collect.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > collect.ts <<'EOF'
  class Deck {
    private cards: string[] = []
    add(card: string): void {
      this.cards.push(card)
    }
    [Symbol.iterator](): Iterator<string> {
      return this.cards[Symbol.iterator]()
    }
  }

  const deck = new Deck()
  deck.add("ace")
  deck.add("king")
  deck.add("queen")
  const all = [...deck]
  console.log(all)
  EOF
  node collect.ts
```
